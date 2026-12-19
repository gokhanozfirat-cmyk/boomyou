-- Security hardening (2026-12-19)
--
-- Backend-only: no app release required. Fixes:
--   1. Debug helpers that were left callable by anon (leaked message
--      snippets, file paths, user ids, push token prefixes).
--   2. Anyone could create a fake conversation with any user id and then read
--      that user's whole attachment folder through the storage policy.
--   3. Storage read was "whole folder of anyone you share a conversation
--      with"; now only files actually sent (by their uploader) in a
--      conversation you belong to.
--   4. Anyone could insert a vault_access row for any vault id.
--   5. login_existing_vault had no attempt limit (rumus is public, the code
--      is 6 digits, so it was brute-forceable).
--   6. Invites could spoof from_rumus / from_vault_id, and both parties could
--      rewrite invite identity fields after creation.
--   7. Conversation members could rewrite participant/vault ids.
--   8. Push: per-conversation throttle (also removes the duplicate push caused
--      by both the DB trigger and the app calling send-message-push) and the
--      trigger now sends message_id so the edge function can verify it.

-- ============================================================
-- 1. Remove debug helpers
-- ============================================================
drop function if exists public.debug_push_token_count();
drop function if exists public.debug_get_test_data();
drop function if exists public.debug_push_match();
drop function if exists public.debug_trigger_status();
drop function if exists public.debug_pgnet_activity();
drop function if exists public.debug_storage_info();
drop function if exists public.debug_active_storage_policies();
drop function if exists public.debug_test_storage_access();
drop function if exists public.debug_all_tokens();
drop function if exists public.debug_notif_log();
drop table if exists public.notification_debug_log;

-- Unused by the app and had the same "whole folder" flaw as the old
-- storage policy.
drop function if exists public.create_attachment_signed_url(text, integer);

-- ============================================================
-- Shared helpers
-- ============================================================

-- Internal: does p_user own or have delegated access to p_vault?
create or replace function public.user_can_access_vault(p_user uuid, p_vault uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_user is not null
    and p_vault is not null
    and (
      exists (select 1 from public.vaults v
              where v.id = p_vault and v.user_id = p_user)
      or exists (select 1 from public.vault_access va
                 where va.vault_id = p_vault and va.user_id = p_user)
    );
$$;
revoke all on function public.user_can_access_vault(uuid, uuid) from public, anon, authenticated;
grant execute on function public.user_can_access_vault(uuid, uuid) to service_role;

-- For RLS: the calling user only.
create or replace function public.caller_can_access_vault(p_vault uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.user_can_access_vault(auth.uid(), p_vault);
$$;
revoke all on function public.caller_can_access_vault(uuid) from public, anon;
grant execute on function public.caller_can_access_vault(uuid) to authenticated, service_role;

-- Is p_rumus one of the calling user's identities (own vault, shared vault
-- or global profile rumus)?
create or replace function public.caller_owns_rumus(p_rumus text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null
    and p_rumus is not null
    and (
      exists (select 1 from public.vaults v
              where v.rumus = p_rumus and v.user_id = auth.uid())
      or exists (select 1 from public.vaults v
                 join public.vault_access va on va.vault_id = v.id
                 where v.rumus = p_rumus and va.user_id = auth.uid())
      or exists (select 1 from public.user_profiles p
                 where p.rumus = p_rumus and p.id = auth.uid())
    );
$$;
revoke all on function public.caller_owns_rumus(text) from public, anon;
grant execute on function public.caller_owns_rumus(text) to authenticated, service_role;

-- ============================================================
-- 2. vault_access: only login_existing_vault (security definer) may insert
-- ============================================================
drop policy if exists "vault_access: owner insert" on public.vault_access;

-- ============================================================
-- 3. login_existing_vault: per-rumus attempt limit
--    10 consecutive failures -> 15 minute lock. On failure / lock the
--    function returns null (the app shows "Rumus veya şifre yanlış.");
--    raising would roll back the failure counter.
-- ============================================================
create table if not exists public.vault_login_guard (
  rumus text primary key,
  failed_attempts integer not null default 0,
  lockout_until timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.vault_login_guard enable row level security;
-- No policies: only security definer functions touch this table.

create or replace function public.login_existing_vault(input_rumus text, input_code text)
returns uuid
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  caller uuid;
  normalized_rumus text;
  hashed text;
  target_vault_id uuid;
  g_failed integer := 0;
  g_lock timestamptz;
begin
  caller := auth.uid();
  if caller is null then
    raise exception 'not_authenticated';
  end if;

  normalized_rumus := lower(trim(input_rumus));
  if normalized_rumus is null or normalized_rumus = '' then
    raise exception 'invalid_rumus';
  end if;

  if input_code is null or trim(input_code) !~ '^[0-9]{6}$' then
    raise exception 'invalid_code';
  end if;

  select failed_attempts, lockout_until
    into g_failed, g_lock
  from public.vault_login_guard
  where rumus = normalized_rumus
  for update;

  if g_lock is not null and g_lock > now() then
    return null;
  end if;

  hashed := encode(digest(trim(input_code), 'sha256'), 'hex');

  select v.id
    into target_vault_id
  from public.vaults v
  where v.rumus = normalized_rumus
    and v.code_hash = hashed
    and coalesce(v.is_setup, false) = true
  limit 1;

  if target_vault_id is null then
    g_failed := coalesce(g_failed, 0) + 1;
    insert into public.vault_login_guard as g (rumus, failed_attempts, lockout_until, updated_at)
    values (
      normalized_rumus,
      case when g_failed >= 10 then 0 else g_failed end,
      case when g_failed >= 10 then now() + interval '15 minutes' else null end,
      now()
    )
    on conflict (rumus) do update
      set failed_attempts = excluded.failed_attempts,
          lockout_until = excluded.lockout_until,
          updated_at = excluded.updated_at;
    return null;
  end if;

  delete from public.vault_login_guard where rumus = normalized_rumus;

  insert into public.vault_access(user_id, vault_id, code_hash)
  values (caller, target_vault_id, hashed)
  on conflict (user_id, vault_id) do update
    set code_hash = excluded.code_hash;

  return target_vault_id;
end;
$$;
revoke all on function public.login_existing_vault(text, text) from public, anon;
grant execute on function public.login_existing_vault(text, text) to authenticated;

-- ============================================================
-- 4. Invites: server decides sender identity; identity fields immutable
-- ============================================================
create or replace function public.guard_invite_insert()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rumus text;
begin
  if auth.uid() is null then
    return new; -- server-side insert
  end if;

  new.from_user_id := auth.uid();
  new.status := 'pending';
  new.conversation_id := null;

  if new.from_vault_id is not null then
    if not public.user_can_access_vault(auth.uid(), new.from_vault_id) then
      raise exception 'invalid_from_vault';
    end if;
    select rumus into v_rumus from public.vaults where id = new.from_vault_id;
  else
    select rumus into v_rumus from public.user_profiles where id = auth.uid();
  end if;

  if v_rumus is not null and trim(v_rumus) <> '' then
    new.from_rumus := v_rumus;
  elsif not public.caller_owns_rumus(new.from_rumus) then
    raise exception 'invalid_from_rumus';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_guard_invite_insert on public.invites;
create trigger trg_guard_invite_insert
  before insert on public.invites
  for each row execute function public.guard_invite_insert();

create or replace function public.guard_invite_update()
returns trigger
language plpgsql
as $$
begin
  if auth.uid() is null then
    return new;
  end if;

  if new.from_user_id is distinct from old.from_user_id
     or new.from_rumus is distinct from old.from_rumus
     or new.to_rumus is distinct from old.to_rumus
     or new.created_at is distinct from old.created_at
     or (new.from_vault_id is distinct from old.from_vault_id
         and new.from_vault_id is not null) then
    raise exception 'invite_identity_immutable';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_guard_invite_update on public.invites;
create trigger trg_guard_invite_update
  before update on public.invites
  for each row execute function public.guard_invite_update();

-- ============================================================
-- 5. Conversations: created only by accepting a pending invite;
--    member / vault ids cannot be rewritten afterwards.
-- ============================================================
create or replace function public.caller_has_pending_invite_from(
  p_from_user uuid,
  p_from_vault uuid
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.invites i
    where i.from_user_id = p_from_user
      and i.status = 'pending'
      and i.from_vault_id is not distinct from p_from_vault
      and public.caller_owns_rumus(i.to_rumus)
  );
$$;
revoke all on function public.caller_has_pending_invite_from(uuid, uuid) from public, anon;
grant execute on function public.caller_has_pending_invite_from(uuid, uuid) to authenticated, service_role;

drop policy if exists "conversations: initiator insert" on public.conversations;
drop policy if exists "conversations: invite accept insert" on public.conversations;
create policy "conversations: invite accept insert"
  on public.conversations for insert
  to authenticated
  with check (
    auth.uid() = participant_id
    and initiator_id is not null
    and (participant_vault_id is null
         or public.caller_can_access_vault(participant_vault_id))
    and public.caller_has_pending_invite_from(initiator_id, initiator_vault_id)
  );

create or replace function public.guard_conversation_identity()
returns trigger
language plpgsql
as $$
begin
  if auth.uid() is null then
    return new;
  end if;

  -- Changing to NULL is allowed (FK "on delete set null" actions).
  if (new.initiator_id is distinct from old.initiator_id and new.initiator_id is not null)
     or (new.participant_id is distinct from old.participant_id and new.participant_id is not null)
     or (new.initiator_vault_id is distinct from old.initiator_vault_id and new.initiator_vault_id is not null)
     or (new.participant_vault_id is distinct from old.participant_vault_id and new.participant_vault_id is not null) then
    raise exception 'conversation_identity_immutable';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_guard_conversation_identity on public.conversations;
create trigger trg_guard_conversation_identity
  before update on public.conversations
  for each row execute function public.guard_conversation_identity();

-- ============================================================
-- 6. Storage: read only own files, or files their uploader actually sent
--    in a conversation the reader belongs to.
-- ============================================================
create or replace function public.chat_attachment_readable_for(
  p_user uuid,
  p_object text,
  p_conversation uuid default null
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_user is not null
    and coalesce(p_object, '') <> ''
    and (
      split_part(p_object, '/', 1) = p_user::text
      or exists (
        select 1
        from public.messages m
        join public.conversations c on c.id = m.conversation_id
        where (p_conversation is null or c.id = p_conversation)
          and m.sender_id::text = split_part(p_object, '/', 1)
          and strpos(m.content, p_object) > 0
          and (
            c.initiator_id = p_user
            or c.participant_id = p_user
            or public.user_can_access_vault(p_user, c.initiator_vault_id)
            or public.user_can_access_vault(p_user, c.participant_vault_id)
          )
      )
    );
$$;
revoke all on function public.chat_attachment_readable_for(uuid, text, uuid) from public, anon, authenticated;
grant execute on function public.chat_attachment_readable_for(uuid, text, uuid) to service_role;

create or replace function public.chat_attachment_readable(p_object text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.chat_attachment_readable_for(auth.uid(), p_object, null);
$$;
revoke all on function public.chat_attachment_readable(text) from public, anon;
grant execute on function public.chat_attachment_readable(text) to authenticated, service_role;

drop policy if exists "chat_attachments: participants read" on storage.objects;
create policy "chat_attachments: participants read"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'chat_attachments'
    and public.chat_attachment_readable(name)
  );

-- ============================================================
-- 7. Push: throttle + trigger sends message_id
-- ============================================================
create table if not exists public.push_throttle (
  conversation_id uuid not null,
  sender_id uuid not null,
  last_sent_at timestamptz not null,
  primary key (conversation_id, sender_id)
);
alter table public.push_throttle enable row level security;
-- No policies: only the edge function (service role) uses it.

create or replace function public.claim_push_slot(
  p_conversation uuid,
  p_sender uuid,
  p_window_seconds integer default 5
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  claimed boolean;
begin
  insert into public.push_throttle as t (conversation_id, sender_id, last_sent_at)
  values (p_conversation, p_sender, now())
  on conflict (conversation_id, sender_id) do update
    set last_sent_at = excluded.last_sent_at
    where t.last_sent_at < now() - make_interval(secs => p_window_seconds)
  returning true into claimed;
  return coalesce(claimed, false);
end;
$$;
revoke all on function public.claim_push_slot(uuid, uuid, integer) from public, anon, authenticated;
grant execute on function public.claim_push_slot(uuid, uuid, integer) to service_role;

create or replace function public.trigger_send_push_on_message()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  edge_url text;
  svc_key  text;
begin
  begin
    select decrypted_secret into edge_url
    from vault.decrypted_secrets
    where name = 'send_message_push_url'
    limit 1;
  exception when others then
    edge_url := null;
  end;
  if edge_url is null or edge_url = '' then
    edge_url := 'https://pzxkjjdhwypedwxkwrxo.supabase.co/functions/v1/send-message-push';
  end if;

  begin
    select decrypted_secret into svc_key
    from vault.decrypted_secrets
    where name = 'supabase_service_role_key'
    limit 1;
  exception when others then
    svc_key := null;
  end;

  -- Fallback: the public anon key. The edge function then verifies the
  -- message by message_id, so this key grants nothing by itself.
  if svc_key is null or svc_key = '' then
    svc_key := 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InB6eGtqamRod3lwZWR3eGt3cnhvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NzQzNzE5MzgsImV4cCI6MjA4OTk0NzkzOH0.DNGmT0K8zSujrW4JPoNqtBCMbXaS7eZFNuMPUqlYxfA';
  end if;

  perform net.http_post(
    url     := edge_url,
    headers := jsonb_build_object(
      'Content-Type',  'application/json',
      'Authorization', 'Bearer ' || svc_key
    ),
    body    := jsonb_build_object(
      'message_id', NEW.id,
      'conversation_id', NEW.conversation_id,
      'sender_id', NEW.sender_id,
      'sender_vault_id', NEW.sender_vault_id
    )
  );

  return NEW;
exception
  when others then
    raise warning 'push notification trigger failed: %', SQLERRM;
    return NEW;
end;
$$;

-- ============================================================
-- 8. check_vault_code_guarded: pgcrypto lives in "extensions" on Supabase;
--    with search_path = public only, digest() is not found.
-- ============================================================
alter function public.check_vault_code_guarded(text) set search_path = public, extensions;

-- ============================================================
-- 9. Policies that exist only in production (created outside migrations)
-- ============================================================
-- Anyone (even anon) could upload anywhere in chat_attachments, including
-- into another user's folder. "chat_attachments: owner insert" already lets
-- users upload into their own folder, which is what the app does.
drop policy if exists "allow_upload 5i2qmh_0" on storage.objects;

-- Vault-based message insert did not check sender_id, so a vault member
-- could post as the other party (and pass the attachment check above).
drop policy if exists "messages_insert" on public.messages;
create policy "messages_insert"
  on public.messages for insert
  to authenticated
  with check (
    auth.uid() = sender_id
    and (sender_vault_id is null or public.caller_can_access_vault(sender_vault_id))
    and exists (
      select 1 from public.conversations c
      where c.id = messages.conversation_id
        and (
          public.caller_can_access_vault(c.initiator_vault_id)
          or public.caller_can_access_vault(c.participant_vault_id)
        )
    )
  );
