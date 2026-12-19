-- Read markers and archiving for vault-access sessions (2026-12-19)
--
-- Problem: mark_messages_read_at, archive_expired_read_messages and
-- archive_one_time_message only recognised the reader as a conversation
-- member by user id (initiator_id / participant_id). Users who open their
-- vault from another device or after a reinstall get a new anonymous user id
-- and reach the conversation through vault_access, so:
--   * read_at was never stamped -> the archive cron (archive_due_read_messages,
--     read_at + 1 hour) never moved their messages off the chat screen;
--   * one-time photos could not be archived after viewing, so they stayed
--     viewable.
-- Messages are moved to message_archive / one_time_photo_archive, never
-- deleted from the database.

-- Which side of the conversation is the caller on? Returns that side's vault
-- id, preferring p_hint_vault when the caller may act for it.
create or replace function public.caller_conversation_vault(
  p_conversation uuid,
  p_hint_vault uuid default null
)
returns uuid
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  c record;
  caller uuid := auth.uid();
begin
  if caller is null or p_conversation is null then
    return null;
  end if;

  select initiator_id, participant_id, initiator_vault_id, participant_vault_id
    into c
  from public.conversations
  where id = p_conversation;
  if not found then
    return null;
  end if;

  if p_hint_vault is not null
     and p_hint_vault in (c.initiator_vault_id, c.participant_vault_id)
     and (
       (p_hint_vault = c.initiator_vault_id and c.initiator_id = caller)
       or (p_hint_vault = c.participant_vault_id and c.participant_id = caller)
       or public.user_can_access_vault(caller, p_hint_vault)
     ) then
    return p_hint_vault;
  end if;

  if c.initiator_id = caller then return c.initiator_vault_id; end if;
  if c.participant_id = caller then return c.participant_vault_id; end if;
  if public.user_can_access_vault(caller, c.initiator_vault_id) then return c.initiator_vault_id; end if;
  if public.user_can_access_vault(caller, c.participant_vault_id) then return c.participant_vault_id; end if;
  return null;
end;
$$;
revoke all on function public.caller_conversation_vault(uuid, uuid) from public, anon;
grant execute on function public.caller_conversation_vault(uuid, uuid) to authenticated, service_role;

-- Is the caller a member of the conversation (by user id or through a vault)?
create or replace function public.caller_in_conversation(p_conversation uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.conversations c
    where c.id = p_conversation
      and (
        c.initiator_id = auth.uid()
        or c.participant_id = auth.uid()
        or public.user_can_access_vault(auth.uid(), c.initiator_vault_id)
        or public.user_can_access_vault(auth.uid(), c.participant_vault_id)
      )
  );
$$;
revoke all on function public.caller_in_conversation(uuid) from public, anon;
grant execute on function public.caller_in_conversation(uuid) to authenticated, service_role;

-- ------------------------------------------------------------
-- mark_messages_read_at
-- ------------------------------------------------------------
create or replace function public.mark_messages_read_at(
  input_conversation_id uuid,
  input_reader_vault_id uuid
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  caller uuid;
  reader_vault uuid;
  updated_count integer := 0;
begin
  caller := auth.uid();
  if caller is null then
    raise exception 'not_authenticated';
  end if;

  if input_conversation_id is null or input_reader_vault_id is null then
    return 0;
  end if;

  if not public.caller_in_conversation(input_conversation_id) then
    raise exception 'forbidden';
  end if;

  reader_vault := coalesce(
    public.caller_conversation_vault(input_conversation_id, input_reader_vault_id),
    input_reader_vault_id
  );

  -- Stamp read_at on messages from the other party, first read only.
  update public.messages
  set read_at = now()
  where conversation_id = input_conversation_id
    and read_at is null
    and (
      sender_vault_id is distinct from reader_vault
      or (sender_vault_id is null and sender_id <> caller)
    );

  get diagnostics updated_count = row_count;
  return coalesce(updated_count, 0);
end;
$$;
revoke all on function public.mark_messages_read_at(uuid, uuid) from public, anon;
grant execute on function public.mark_messages_read_at(uuid, uuid) to authenticated;

-- ------------------------------------------------------------
-- archive_expired_read_messages (called by the chat screen)
-- ------------------------------------------------------------
create or replace function public.archive_expired_read_messages(
  input_conversation_id uuid,
  input_vault_id uuid,
  input_read_before timestamptz  -- kept for API compat; read_at + 1 hour is used
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  caller uuid;
  caller_vault_id uuid;
  deleted_count integer := 0;
begin
  caller := auth.uid();
  if caller is null then
    raise exception 'not_authenticated';
  end if;

  if input_conversation_id is null then
    return 0;
  end if;

  if not public.caller_in_conversation(input_conversation_id) then
    raise exception 'forbidden';
  end if;

  caller_vault_id := public.caller_conversation_vault(input_conversation_id, input_vault_id);
  if caller_vault_id is null then
    return 0;
  end if;

  with candidates as (
    select m.id, m.conversation_id, m.sender_id, m.sender_vault_id, m.content, m.created_at
    from public.messages m
    where m.conversation_id = input_conversation_id
      and m.read_at is not null
      and m.read_at <= (now() - interval '1 hour')
  ),
  archived as (
    insert into public.message_archive (
      source_message_id, conversation_id, sender_id, sender_vault_id, content,
      created_at, archived_at, archived_by_user_id, archived_reason
    )
    select c.id, c.conversation_id, c.sender_id, c.sender_vault_id, c.content,
           c.created_at, now(), caller, 'read_expired_1h'
    from candidates c
    on conflict (source_message_id) do nothing
    returning source_message_id
  ),
  deleted as (
    delete from public.messages m
    using candidates c
    where m.id = c.id
    returning m.id
  )
  select count(*)::integer into deleted_count from deleted;

  return coalesce(deleted_count, 0);
end;
$$;
revoke all on function public.archive_expired_read_messages(uuid, uuid, timestamptz) from public, anon;
grant execute on function public.archive_expired_read_messages(uuid, uuid, timestamptz) to authenticated;

-- ------------------------------------------------------------
-- archive_one_time_message
-- ------------------------------------------------------------
create or replace function public.archive_one_time_message(input_message_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  caller uuid;
  msg_row public.messages%rowtype;
begin
  caller := auth.uid();
  if caller is null then
    raise exception 'not_authenticated';
  end if;

  if exists (select 1 from public.one_time_photo_archive otp
             where otp.source_message_id = input_message_id) then
    return true;
  end if;

  if exists (select 1 from public.message_archive ma
             where ma.source_message_id = input_message_id) then
    return true;
  end if;

  select m.* into msg_row
  from public.messages m
  where m.id = input_message_id
    and public.caller_in_conversation(m.conversation_id)
  limit 1;

  if not found then
    return false;
  end if;

  insert into public.one_time_photo_archive (
    source_message_id, conversation_id, sender_id, sender_vault_id, content,
    created_at, opened_at, opened_by_user_id
  )
  values (
    msg_row.id, msg_row.conversation_id, msg_row.sender_id, msg_row.sender_vault_id,
    msg_row.content, msg_row.created_at, now(), caller
  )
  on conflict (source_message_id) do nothing;

  delete from public.messages where id = msg_row.id;

  return true;
end;
$$;
revoke all on function public.archive_one_time_message(uuid) from public, anon;
grant execute on function public.archive_one_time_message(uuid) to authenticated;

-- ------------------------------------------------------------
-- Backfill: messages the recipient already opened (conversation_reads says
-- so) but that never got read_at because of the bug above. Uses the
-- recipient's last_read_at, so the cron archives them one hour after that.
-- ------------------------------------------------------------
update public.messages m
set read_at = cr.last_read_at
from public.conversations c, public.conversation_reads cr
where m.read_at is null
  and c.id = m.conversation_id
  and cr.conversation_id = m.conversation_id
  and cr.vault_id in (c.initiator_vault_id, c.participant_vault_id)
  and cr.vault_id is distinct from m.sender_vault_id
  and m.sender_vault_id is not null
  and cr.last_read_at >= m.created_at;
