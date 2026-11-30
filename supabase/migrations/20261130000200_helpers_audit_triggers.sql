-- =====================================================================
-- KINGS OF THE COURT — 0200 AUTH HELPERS, AUDIT, INTEGRITY TRIGGERS
-- =====================================================================

grant usage on schema private to anon, authenticated, service_role;

-- ---------------------------------------------------------------------
-- Authorization predicates (SECURITY DEFINER so they can be used inside
-- RLS policies without recursive policy evaluation).
-- ---------------------------------------------------------------------
create or replace function private.current_role_name()
returns text language sql stable security definer set search_path = '' as $$
  select p.role from public.profiles p where p.id = auth.uid() and p.is_active
$$;

create or replace function private.is_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(private.current_role_name() = 'admin', false)
$$;

create or replace function private.is_staff()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(private.current_role_name() in ('admin', 'operator'), false)
$$;

-- Operator permissions: admin always true. Operators default to TRUE for
-- match-day permissions and FALSE for sensitive ones, overridable through
-- profiles.permissions = {"<permission>": true|false}.
create or replace function private.has_permission(p_permission text)
returns boolean language sql stable security definer set search_path = '' as $$
  select case
    when p.role = 'admin' then true
    when p.role = 'operator' then coalesce(
      (p.permissions ->> p_permission)::boolean,
      p_permission in ('match_status', 'match_score', 'match_events', 'match_finalize',
                       'view_teams', 'view_players', 'request_reopen'))
    else false
  end
  from public.profiles p where p.id = auth.uid() and p.is_active
$$;

create or replace function private.is_team_captain(p_team_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.team_captains tc
                 where tc.team_id = p_team_id and tc.profile_id = auth.uid())
$$;

create or replace function private.is_team_player(p_team_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.team_rosters r join public.players pl on pl.id = r.player_id
                 where r.team_id = p_team_id and pl.profile_id = auth.uid() and r.status <> 'removed')
$$;

create or replace function private.is_team_member(p_team_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.is_team_captain(p_team_id) or private.is_team_player(p_team_id)
$$;

create or replace function private.is_tournament_captain(p_tournament_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.team_captains tc join public.teams t on t.id = tc.team_id
                 where t.tournament_id = p_tournament_id and tc.profile_id = auth.uid())
$$;

create or replace function private.is_tournament_participant(p_tournament_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.is_tournament_captain(p_tournament_id) or exists (
    select 1 from public.team_rosters r join public.players pl on pl.id = r.player_id
    where r.tournament_id = p_tournament_id and pl.profile_id = auth.uid() and r.status <> 'removed')
$$;

create or replace function private.is_tournament_public(p_tournament_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select t.is_published from public.tournaments t where t.id = p_tournament_id), false)
$$;

-- Can the current caller (anon included) read this tournament's data?
create or replace function private.can_view_tournament(p_tournament_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.is_tournament_public(p_tournament_id)
      or private.is_staff()
      or private.is_tournament_participant(p_tournament_id)
$$;

create or replace function private.my_player_id()
returns uuid language sql stable security definer set search_path = '' as $$
  select pl.id from public.players pl where pl.profile_id = auth.uid()
$$;

-- Captain of any team in which the player is (or was) rostered.
create or replace function private.is_captain_of_player(p_player_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.team_rosters r
                 join public.team_captains tc on tc.team_id = r.team_id
                 where r.player_id = p_player_id and tc.profile_id = auth.uid() and r.status <> 'removed')
$$;

create or replace function private.can_view_player(p_player_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.is_staff()
      or exists (select 1 from public.players pl where pl.id = p_player_id and pl.profile_id = auth.uid())
      or exists (select 1 from public.team_rosters r
                 where r.player_id = p_player_id and r.status <> 'removed'
                   and private.can_view_tournament(r.tournament_id))
$$;

create or replace function private.try_uuid(p_text text)
returns uuid language plpgsql immutable as $$
begin
  return p_text::uuid;
exception when others then
  return null;
end $$;

grant execute on function
  private.current_role_name(), private.is_admin(), private.is_staff(), private.has_permission(text),
  private.is_team_captain(uuid), private.is_team_player(uuid), private.is_team_member(uuid),
  private.is_tournament_captain(uuid), private.is_tournament_participant(uuid),
  private.is_tournament_public(uuid), private.can_view_tournament(uuid), private.my_player_id(),
  private.is_captain_of_player(uuid), private.can_view_player(uuid), private.try_uuid(text)
to anon, authenticated, service_role;

-- Raise a uniform permission error.
create or replace function private.require(p_condition boolean, p_message text default 'Permission denied')
returns void language plpgsql as $$
begin
  if not coalesce(p_condition, false) then
    raise exception '%', p_message using errcode = '42501';
  end if;
end $$;

-- Internal "trusted operation" flag. Set (transaction-locally) only by the
-- SECURITY DEFINER routines in this schema; clients cannot set it because
-- set_config is not exposed through the Data API.
create or replace function private.begin_trusted(p_reason text default null)
returns void language plpgsql as $$
begin
  perform set_config('kotc.trusted_depth',
    (coalesce(nullif(current_setting('kotc.trusted_depth', true), ''), '0')::int + 1)::text, true);
  if p_reason is not null then
    perform set_config('kotc.audit_reason', p_reason, true);
  end if;
end $$;

create or replace function private.end_trusted()
returns void language plpgsql as $$
declare v_depth int := greatest(coalesce(nullif(current_setting('kotc.trusted_depth', true), ''), '0')::int - 1, 0);
begin
  perform set_config('kotc.trusted_depth', v_depth::text, true);
  if v_depth = 0 then
    perform set_config('kotc.audit_reason', '', true);
  end if;
end $$;

create or replace function private.is_trusted()
returns boolean language sql stable as $$
  select coalesce(nullif(current_setting('kotc.trusted_depth', true), ''), '0')::int > 0
$$;

-- Privileged context: SQL editor / migrations / service role (no end-user JWT).
create or replace function private.is_backend_context()
returns boolean language sql stable as $$
  select auth.uid() is null and session_user not in ('anon', 'authenticated')
         and current_setting('role', true) not in ('anon', 'authenticated')
$$;

-- ---------------------------------------------------------------------
-- AUDIT
-- ---------------------------------------------------------------------
create or replace function private.log_audit(
  p_action text, p_entity_type text, p_entity_id uuid, p_tournament_id uuid,
  p_old jsonb default null, p_new jsonb default null, p_reason text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  insert into public.audit_logs (actor_id, actor_role, tournament_id, action, entity_type, entity_id,
                                 old_data, new_data, reason)
  values (auth.uid(), coalesce(private.current_role_name(), case when auth.uid() is null then 'system' end),
          p_tournament_id, p_action, p_entity_type, p_entity_id, p_old, p_new,
          coalesce(nullif(p_reason, ''), nullif(current_setting('kotc.audit_reason', true), '')))
  returning id into v_id;
  return v_id;
end $$;

-- Generic row-change audit trigger. TG_ARGV[0] = entity type.
create or replace function private.audit_row_change()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_old jsonb := case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end;
  v_new jsonb := case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end;
  v_row jsonb := coalesce(v_new, v_old);
  v_tournament uuid;
begin
  if tg_op = 'UPDATE' and (v_old - 'updated_at' - 'sort_key') = (v_new - 'updated_at' - 'sort_key') then
    return new;
  end if;
  v_tournament := private.try_uuid(v_row ->> 'tournament_id');
  if v_tournament is not null and not exists (select 1 from public.tournaments where id = v_tournament) then
    v_tournament := null;  -- tournament is being deleted
  end if;
  perform private.log_audit(lower(tg_op), tg_argv[0], private.try_uuid(v_row ->> 'id'), v_tournament, v_old, v_new);
  return coalesce(new, old);
end $$;

-- Audit rows can never be changed or deleted (not even by admins).
create or replace function private.audit_logs_immutable()
returns trigger language plpgsql as $$
begin
  raise exception 'Audit log entries are immutable' using errcode = '42501';
end $$;

create trigger audit_logs_no_update before update or delete on public.audit_logs
  for each row execute function private.audit_logs_immutable();
create trigger audit_logs_no_truncate before truncate on public.audit_logs
  for each statement execute function private.audit_logs_immutable();
revoke update, delete, truncate on public.audit_logs from anon, authenticated;

-- ---------------------------------------------------------------------
-- updated_at maintenance
-- ---------------------------------------------------------------------
create or replace function private.touch_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

do $$
declare t text;
begin
  foreach t in array array['profiles', 'tournaments', 'clubs', 'teams', 'team_private', 'players',
                           'player_private', 'team_rosters', 'matches', 'announcements', 'app_settings']
  loop
    execute format('create trigger %I before update on public.%I for each row execute function private.touch_updated_at()',
                   t || '_touch_updated_at', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- New auth user -> profile + automatic link of pending invitations.
-- The role is NEVER taken from user-supplied metadata.
-- ---------------------------------------------------------------------
create or replace function private.link_invitations_for(p_profile_id uuid, p_email text)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_inv record;
  v_count integer := 0;
  v_rank constant jsonb := '{"player": 1, "captain": 2, "operator": 3, "admin": 4}';
  v_current text;
begin
  if p_email is null then return 0; end if;
  perform private.begin_trusted('invitation accepted');
  for v_inv in
    select i.* from public.invitations i
    where lower(i.email) = lower(p_email) and i.status in ('pending', 'sent') and i.expires_at > now()
    order by i.created_at
  loop
    -- staff invitations only count when issued by an admin
    if v_inv.invite_role in ('operator', 'admin') and not exists (
         select 1 from public.profiles a where a.id = v_inv.invited_by and a.role = 'admin') then
      continue;
    end if;

    if v_inv.player_id is not null then
      update public.players set profile_id = p_profile_id
      where id = v_inv.player_id and (profile_id is null or profile_id = p_profile_id);
    end if;

    if v_inv.invite_role = 'captain' and v_inv.team_id is not null then
      insert into public.team_captains (team_id, profile_id, is_primary)
      values (v_inv.team_id, p_profile_id,
              not exists (select 1 from public.team_captains where team_id = v_inv.team_id and is_primary))
      on conflict (team_id, profile_id) do nothing;
    end if;

    select role into v_current from public.profiles where id = p_profile_id;
    if (v_rank ->> v_inv.invite_role)::int > coalesce((v_rank ->> v_current)::int, 0) then
      update public.profiles set role = v_inv.invite_role where id = p_profile_id;
    end if;

    update public.invitations
       set status = 'accepted', accepted_at = now(), accepted_profile_id = p_profile_id
     where id = v_inv.id;
    v_count := v_count + 1;
  end loop;
  perform private.end_trusted();
  return v_count;
end $$;

create or replace function private.handle_new_auth_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, full_name, email, role)
  values (new.id,
          coalesce(nullif(new.raw_user_meta_data ->> 'full_name', ''), split_part(coalesce(new.email, ''), '@', 1)),
          new.email, 'player')
  on conflict (id) do nothing;
  perform private.link_invitations_for(new.id, new.email);
  return new;
end $$;

create trigger on_auth_user_created after insert on auth.users
  for each row execute function private.handle_new_auth_user();

-- ---------------------------------------------------------------------
-- Profiles: users cannot change their own role / permissions / status.
-- ---------------------------------------------------------------------
create or replace function private.guard_profile_update()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (new.role, new.permissions, new.is_active, new.id) is distinct from (old.role, old.permissions, old.is_active, old.id)
     and not (private.is_admin() or private.is_trusted() or private.is_backend_context()) then
    raise exception 'Only administrators can change roles, permissions or account status' using errcode = '42501';
  end if;
  if new.email is distinct from old.email and not (private.is_trusted() or private.is_backend_context()) then
    raise exception 'E-mail is managed by authentication' using errcode = '42501';
  end if;
  return new;
end $$;

create trigger profiles_guard before update on public.profiles
  for each row execute function private.guard_profile_update();
create trigger profiles_audit_role after update of role, permissions, is_active on public.profiles
  for each row execute function private.audit_row_change('profile');

-- Players: a player editing his own record may only change the photo.
create or replace function private.guard_player_update()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if private.is_admin() or private.is_trusted() or private.is_backend_context() then
    return new;
  end if;
  if (to_jsonb(new) - 'photo_url' - 'updated_at') <> (to_jsonb(old) - 'photo_url' - 'updated_at') then
    raise exception 'Only the photo can be changed here' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger players_guard before update on public.players
  for each row execute function private.guard_player_update();

-- ---------------------------------------------------------------------
-- Captains: keep teams.captain_profile_id in sync with the primary captain
-- ---------------------------------------------------------------------
create or replace function private.sync_primary_captain()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_team uuid := coalesce(new.team_id, old.team_id);
begin
  update public.teams t
     set captain_profile_id = (select tc.profile_id from public.team_captains tc
                               where tc.team_id = v_team and tc.is_primary limit 1)
   where t.id = v_team;
  return null;
end $$;
create trigger team_captains_sync after insert or update or delete on public.team_captains
  for each row execute function private.sync_primary_captain();
create trigger team_captains_audit after insert or update or delete on public.team_captains
  for each row execute function private.audit_row_change('team_captain');

-- ---------------------------------------------------------------------
-- Matches: finalized results cannot be changed silently.
-- ---------------------------------------------------------------------
create or replace function private.guard_match_update()
returns trigger language plpgsql as $$
begin
  if private.is_trusted() or private.is_backend_context() then
    return new;
  end if;
  if old.status = 'completed' then
    raise exception 'Match % is finalized. Use reopen_match (admin, with a reason).', old.match_number
      using errcode = '42501';
  end if;
  if new.status = 'completed' then
    raise exception 'Use finalize_match to complete a match' using errcode = '42501';
  end if;
  if (new.home_score, new.away_score, new.home_penalties, new.away_penalties, new.winner_team_id, new.decided_by,
      new.finalized_at, new.finalized_by, new.next_match_id, new.next_match_slot,
      new.loser_next_match_id, new.loser_next_match_slot, new.draw_id)
     is distinct from
     (old.home_score, old.away_score, old.home_penalties, old.away_penalties, old.winner_team_id, old.decided_by,
      old.finalized_at, old.finalized_by, old.next_match_id, old.next_match_slot,
      old.loser_next_match_id, old.loser_next_match_slot, old.draw_id) then
    raise exception 'Scores, winners and bracket links are changed only through the match RPCs' using errcode = '42501';
  end if;
  if old.status in ('live', 'paused') and (new.home_team_id, new.away_team_id) is distinct from (old.home_team_id, old.away_team_id) then
    raise exception 'Teams cannot be changed after kick-off' using errcode = '42501';
  end if;
  return new;
end $$;

create or replace function private.guard_match_delete()
returns trigger language plpgsql as $$
begin
  if old.status in ('live', 'paused', 'completed') and not (private.is_trusted() or private.is_backend_context()) then
    raise exception 'Started or finalized matches cannot be deleted' using errcode = '42501';
  end if;
  return old;
end $$;

create trigger matches_guard before update on public.matches
  for each row execute function private.guard_match_update();
create trigger matches_guard_delete before delete on public.matches
  for each row execute function private.guard_match_delete();
create trigger matches_audit after insert or update or delete on public.matches
  for each row execute function private.audit_row_change('match');

-- ---------------------------------------------------------------------
-- Match events: consistency with match, team and roster.
-- ---------------------------------------------------------------------
create or replace function private.validate_match_event()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_match public.matches;
begin
  select * into v_match from public.matches where id = new.match_id;
  if not found then raise exception 'Match not found'; end if;
  new.tournament_id := v_match.tournament_id;
  if new.team_id not in (coalesce(v_match.home_team_id, '00000000-0000-0000-0000-000000000000'),
                         coalesce(v_match.away_team_id, '00000000-0000-0000-0000-000000000000')) then
    raise exception 'Team does not play in this match';
  end if;
  if new.player_id is not null and not exists (
       select 1 from public.team_rosters r
       where r.team_id = new.team_id and r.player_id = new.player_id and r.status in ('active', 'suspended', 'inactive')) then
    raise exception 'Player is not in the roster of this team';
  end if;
  return new;
end $$;
create trigger match_events_validate before insert or update on public.match_events
  for each row execute function private.validate_match_event();
create trigger match_events_audit after insert or update or delete on public.match_events
  for each row execute function private.audit_row_change('match_event');

-- ---------------------------------------------------------------------
-- Draws: draw_data is frozen after creation; no silent edits.
-- ---------------------------------------------------------------------
create or replace function private.guard_draw_update()
returns trigger language plpgsql as $$
begin
  if new.draw_data is distinct from old.draw_data or new.tournament_id <> old.tournament_id
     or new.draw_type <> old.draw_type or new.performed_at <> old.performed_at then
    raise exception 'A draw result can never be modified. Cancel it (with a reason) and run a new draw.'
      using errcode = '42501';
  end if;
  if old.status = 'cancelled' then
    raise exception 'Cancelled draws are final' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger draws_guard before update on public.draws
  for each row execute function private.guard_draw_update();
create or replace function private.guard_draw_delete()
returns trigger language plpgsql as $$
begin
  raise exception 'Official draws are permanent records. Cancel the draw (or archive the tournament) instead of deleting it.'
    using errcode = '42501';
end $$;
create trigger draws_guard_delete before delete on public.draws
  for each row when (old.status <> 'pending')
  execute function private.guard_draw_delete();

-- ---------------------------------------------------------------------
-- Remaining audited entities
-- ---------------------------------------------------------------------
create trigger teams_audit after insert or update or delete on public.teams
  for each row execute function private.audit_row_change('team');
create trigger team_rosters_audit after insert or update or delete on public.team_rosters
  for each row execute function private.audit_row_change('roster');
create trigger tournaments_audit after insert or update or delete on public.tournaments
  for each row execute function private.audit_row_change('tournament');
create trigger awards_audit after insert or update or delete on public.tournament_awards
  for each row execute function private.audit_row_change('award');

-- Announcements: stamp published_at
create or replace function private.announcement_publish_stamp()
returns trigger language plpgsql as $$
begin
  if new.published and (tg_op = 'INSERT' or not old.published) and new.published_at is null then
    new.published_at := now();
  end if;
  return new;
end $$;
create trigger announcements_publish_stamp before insert or update on public.announcements
  for each row execute function private.announcement_publish_stamp();

-- Tournaments: stamp creator
create or replace function private.tournament_set_creator()
returns trigger language plpgsql as $$
begin
  new.created_by := coalesce(new.created_by, auth.uid());
  return new;
end $$;
create trigger tournaments_set_creator before insert on public.tournaments
  for each row execute function private.tournament_set_creator();

-- Internal-only routines must never be executable by API roles.
revoke execute on function private.require(boolean, text), private.begin_trusted(text), private.end_trusted(),
  private.log_audit(text, text, uuid, uuid, jsonb, jsonb, text), private.link_invitations_for(uuid, text)
  from public, anon, authenticated;
