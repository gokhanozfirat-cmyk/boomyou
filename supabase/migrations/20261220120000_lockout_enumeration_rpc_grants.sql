-- 1) Vault login brute-force: escalating per-rumus lockout + per-caller cap.
--    5 wrong codes -> lock 15 min, doubling on each further lock (30m, 1h,
--    2h ... capped at 24h). Lock level resets only on a correct login.
--    Each signed-in caller may also fail at most 20 times per hour across all
--    rumuses. The 6-digit code format is unchanged.
alter table public.vault_login_guard
  add column if not exists lock_count integer not null default 0;

create table if not exists public.vault_login_caller_guard (
  user_id uuid primary key,
  window_start timestamptz not null default now(),
  failed_attempts integer not null default 0
);
alter table public.vault_login_caller_guard enable row level security;
revoke all on public.vault_login_caller_guard from anon, authenticated;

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
  g_lock_count integer := 0;
  c_window timestamptz;
  c_failed integer := 0;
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

  -- Per-caller cap: 20 failures per rolling hour window.
  select window_start, failed_attempts into c_window, c_failed
  from public.vault_login_caller_guard where user_id = caller for update;
  if c_window is not null and c_window > now() - interval '1 hour'
     and c_failed >= 20 then
    return null;
  end if;

  -- Per-rumus lock.
  select failed_attempts, lockout_until, lock_count
    into g_failed, g_lock, g_lock_count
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
    g_lock_count := coalesce(g_lock_count, 0);
    if g_failed >= 5 then
      g_lock_count := g_lock_count + 1;
      g_lock := now() + least(
        interval '15 minutes' * power(2, least(g_lock_count - 1, 10)),
        interval '24 hours');
      g_failed := 0;
    else
      g_lock := null;
    end if;

    insert into public.vault_login_guard as g
      (rumus, failed_attempts, lockout_until, lock_count, updated_at)
    values (normalized_rumus, g_failed, g_lock, g_lock_count, now())
    on conflict (rumus) do update
      set failed_attempts = excluded.failed_attempts,
          lockout_until = excluded.lockout_until,
          lock_count = excluded.lock_count,
          updated_at = excluded.updated_at;

    insert into public.vault_login_caller_guard as cg (user_id, window_start, failed_attempts)
    values (caller, now(), 1)
    on conflict (user_id) do update
      set window_start = case when cg.window_start <= now() - interval '1 hour'
                              then now() else cg.window_start end,
          failed_attempts = case when cg.window_start <= now() - interval '1 hour'
                                 then 1 else cg.failed_attempts + 1 end;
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

-- 2) Stop listing every rumus. A profile is readable by its owner (existing
--    policy) and by users who share a conversation or an invite with it.
create or replace function public.caller_knows_user(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and p_user is not null and (
    p_user = auth.uid()
    or exists (
      select 1 from public.conversations c
      where (c.initiator_id = p_user or c.participant_id = p_user)
        and (c.initiator_id = auth.uid() or c.participant_id = auth.uid()
             or public.user_can_access_vault(auth.uid(), c.initiator_vault_id)
             or public.user_can_access_vault(auth.uid(), c.participant_vault_id))
    )
    or exists (
      select 1 from public.invites i
      where (i.from_user_id = p_user and public.caller_owns_rumus(i.to_rumus))
         or (i.from_user_id = auth.uid()
             and i.to_rumus = (select up.rumus from public.user_profiles up where up.id = p_user))
    )
  );
$$;
revoke all on function public.caller_knows_user(uuid) from public, anon;
grant execute on function public.caller_knows_user(uuid) to authenticated;

drop policy if exists "user_profiles: rumus readable by all" on public.user_profiles;
create policy "user_profiles: known users read" on public.user_profiles
  for select to authenticated
  using (public.caller_knows_user(id));

-- 3) Internal functions are not part of the public API.
revoke execute on function public.archive_due_read_messages() from public, anon, authenticated;
revoke execute on function public.archive_messages_older_than_one_hour(timestamptz) from public, anon, authenticated;
revoke execute on function public.trigger_archive_old_messages() from public, anon, authenticated;
revoke execute on function public.trigger_send_push_on_message() from public, anon, authenticated;
revoke execute on function public.guard_invite_insert() from public, anon, authenticated;
revoke execute on function public.check_vault_code_guarded(text) from public, anon;
revoke execute on function public.get_conversation_push_targets(uuid, uuid) from public, anon;
