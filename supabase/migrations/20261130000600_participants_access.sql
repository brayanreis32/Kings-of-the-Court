-- =====================================================================
-- KINGS OF THE COURT — 0600 PARTICIPANTS, ROSTERS, CAPTAINS, ACCESS
-- Individual accounts: every participant gets an invitation to their own
-- Supabase Auth account (no shared passwords). The e-mail itself is sent
-- by the `invite-participant` Edge Function (it needs the service role).
-- =====================================================================

create or replace function private.can_manage_roster(p_team_id uuid, out o_allowed boolean, out o_needs_approval boolean)
language plpgsql stable security definer set search_path = '' as $$
declare v_t public.tournaments;
begin
  o_needs_approval := false;
  if private.is_admin() then o_allowed := true; return; end if;
  select tr.* into v_t from public.tournaments tr join public.teams t on t.tournament_id = tr.id where t.id = p_team_id;
  o_allowed := private.is_team_captain(p_team_id)
               and coalesce((v_t.settings ->> 'captains_can_add_players')::boolean, false)
               and v_t.status in ('draft', 'registration', 'ready', 'live');
  o_needs_approval := coalesce((v_t.settings ->> 'captain_additions_require_approval')::boolean, false);
end $$;

-- ---------------------------------------------------------------------
-- Add a participant (admin, or captain when allowed by the tournament)
-- Steps 1-8 of the access process: player + e-mail + number + team +
-- tournament + account link (if the e-mail already has one) + invitation.
-- ---------------------------------------------------------------------
create or replace function public.add_participant(
  p_team_id uuid, p_full_name text, p_email text default null, p_jersey_number int default null,
  p_position text default null, p_phone text default null, p_existing_player_id uuid default null,
  p_make_captain boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_team public.teams;
  v_t public.tournaments;
  v_perm record;
  v_player uuid := p_existing_player_id;
  v_roster public.team_rosters;
  v_inv uuid;
  v_profile uuid;
  v_count int;
  v_email text := nullif(lower(trim(coalesce(p_email, ''))), '');
begin
  select * into v_team from public.teams where id = p_team_id;
  if not found then raise exception 'Team not found'; end if;
  select * into v_perm from private.can_manage_roster(p_team_id);
  perform private.require(v_perm.o_allowed, 'You are not allowed to add players to this team');
  if p_make_captain then perform private.require(private.is_admin(), 'Only administrators assign captains'); end if;
  select * into v_t from public.tournaments where id = v_team.tournament_id;

  select count(*) into v_count from public.team_rosters where team_id = p_team_id and status <> 'removed';
  if v_count >= private.setting_int(v_t.settings, '{max_players_per_team}', 99) then
    raise exception 'Roster limit reached (% players)', v_count;
  end if;

  perform private.begin_trusted('participant added');
  -- reuse an existing person with the same e-mail (keeps history across editions)
  if v_player is null and v_email is not null then
    select player_id into v_player from public.player_private where lower(email) = v_email;
  end if;
  if v_player is null then
    insert into public.players (full_name, preferred_position) values (trim(p_full_name), p_position) returning id into v_player;
    insert into public.player_private (player_id, email, phone) values (v_player, v_email, p_phone);
  elsif not exists (select 1 from public.players where id = v_player) then
    raise exception 'Player not found';
  end if;

  insert into public.team_rosters (tournament_id, team_id, player_id, jersey_number, position, status)
  values (v_team.tournament_id, p_team_id, v_player, p_jersey_number, p_position,
          case when not private.is_admin() and v_perm.o_needs_approval then 'pending' else 'active' end)
  returning * into v_roster;

  select profile_id into v_profile from public.players where id = v_player;
  if v_profile is null and v_email is not null then
    select id into v_profile from public.profiles where lower(email) = v_email;
    if v_profile is not null then
      update public.players set profile_id = v_profile where id = v_player and profile_id is null;
    end if;
  end if;

  if p_make_captain and v_profile is not null then
    insert into public.team_captains (team_id, profile_id, is_primary)
    values (p_team_id, v_profile, not exists (select 1 from public.team_captains where team_id = p_team_id and is_primary))
    on conflict do nothing;
    update public.profiles set role = 'captain' where id = v_profile and role = 'player';
  end if;

  if v_email is not null and v_profile is null then
    insert into public.invitations (tournament_id, team_id, player_id, email, invite_role, invited_by)
    values (v_team.tournament_id, p_team_id, v_player, v_email,
            case when p_make_captain then 'captain' else 'player' end, auth.uid())
    returning id into v_inv;
  end if;
  perform private.end_trusted();

  return jsonb_build_object('player_id', v_player, 'roster_id', v_roster.id, 'roster_status', v_roster.status,
                            'profile_id', v_profile, 'invitation_id', v_inv,
                            'needs_invite_email', v_inv is not null);
end $$;

-- Update number/position (captain allowed for own team); status admin only.
create or replace function public.update_roster_entry(
  p_roster_id uuid, p_jersey_number int default null, p_position text default null, p_status text default null)
returns public.team_rosters language plpgsql security definer set search_path = '' as $$
declare v_r public.team_rosters;
begin
  select * into v_r from public.team_rosters where id = p_roster_id for update;
  if not found then raise exception 'Roster entry not found'; end if;
  perform private.require(private.is_admin() or private.is_team_captain(v_r.team_id), 'Not allowed');
  if p_status is not null and not private.is_admin() then
    raise exception 'Only administrators can change the participation status. Submit a request instead.' using errcode = '42501';
  end if;
  perform private.begin_trusted('roster updated');
  update public.team_rosters set
    jersey_number = coalesce(p_jersey_number, jersey_number),
    position = coalesce(p_position, position),
    status = coalesce(p_status, status),
    left_at = case when p_status = 'removed' then now() else left_at end
  where id = p_roster_id returning * into v_r;
  perform private.end_trusted();
  return v_r;
end $$;

create or replace function public.remove_roster_entry(p_roster_id uuid, p_reason text)
returns public.team_rosters language plpgsql security definer set search_path = '' as $$
declare v_r public.team_rosters;
begin
  perform private.require(private.is_admin(), 'Only administrators remove players. Captains must submit a request.');
  perform private.require(length(trim(coalesce(p_reason, ''))) >= 5, 'A reason is required');
  perform private.begin_trusted(p_reason);
  update public.team_rosters set status = 'removed', left_at = now() where id = p_roster_id returning * into v_r;
  if not found then raise exception 'Roster entry not found'; end if;
  perform private.end_trusted();
  return v_r;
end $$;

-- ---------------------------------------------------------------------
-- Captain requests -> admin review
-- ---------------------------------------------------------------------
create or replace function public.request_roster_change(
  p_team_id uuid, p_request_type text, p_player_id uuid default null, p_payload jsonb default '{}'::jsonb,
  p_notes text default null)
returns public.roster_change_requests language plpgsql security definer set search_path = '' as $$
declare v_req public.roster_change_requests; v_team public.teams;
begin
  perform private.require(private.is_team_captain(p_team_id) or private.is_admin(), 'Only the team captain can submit requests');
  select * into v_team from public.teams where id = p_team_id;
  if p_player_id is not null and not exists (select 1 from public.team_rosters
       where team_id = p_team_id and player_id = p_player_id and status <> 'removed') then
    raise exception 'Player is not in this team';
  end if;
  insert into public.roster_change_requests (tournament_id, team_id, player_id, request_type, payload, notes, requested_by)
  values (v_team.tournament_id, p_team_id, p_player_id, p_request_type, coalesce(p_payload, '{}'), p_notes, auth.uid())
  returning * into v_req;
  return v_req;
end $$;

create or replace function public.review_roster_change(p_request_id uuid, p_approve boolean, p_notes text default null)
returns public.roster_change_requests language plpgsql security definer set search_path = '' as $$
declare
  v_req public.roster_change_requests;
  v_roster uuid;
begin
  perform private.require(private.is_admin(), 'Only administrators review requests');
  select * into v_req from public.roster_change_requests where id = p_request_id for update;
  if not found or v_req.status <> 'pending' then raise exception 'Request not found or already reviewed'; end if;

  if p_approve then
    select id into v_roster from public.team_rosters
     where team_id = v_req.team_id and player_id = v_req.player_id and status <> 'removed';
    case v_req.request_type
      when 'add_player' then
        perform public.add_participant(v_req.team_id, v_req.payload ->> 'full_name', v_req.payload ->> 'email',
                                       (v_req.payload ->> 'jersey_number')::int, v_req.payload ->> 'position',
                                       v_req.payload ->> 'phone');
      when 'remove_player' then
        perform public.remove_roster_entry(v_roster, coalesce(v_req.notes, 'Approved captain request'));
      when 'change_jersey' then
        perform public.update_roster_entry(v_roster, (v_req.payload ->> 'jersey_number')::int);
      when 'update_player' then
        perform public.update_roster_entry(v_roster, (v_req.payload ->> 'jersey_number')::int,
                                           v_req.payload ->> 'position', v_req.payload ->> 'status');
        perform private.begin_trusted('player data updated by request');
        update public.players set full_name = coalesce(nullif(v_req.payload ->> 'full_name', ''), full_name),
                                  photo_url = coalesce(nullif(v_req.payload ->> 'photo_url', ''), photo_url)
         where id = v_req.player_id;
        perform private.end_trusted();
    end case;
  end if;

  update public.roster_change_requests set status = case when p_approve then 'approved' else 'rejected' end,
         reviewed_by = auth.uid(), reviewed_at = now(), review_notes = p_notes
   where id = p_request_id returning * into v_req;
  perform private.log_audit('roster_request.reviewed', 'roster_change_request', v_req.id, v_req.tournament_id,
                            null, to_jsonb(v_req), p_notes);
  return v_req;
end $$;

-- Approve a captain-added player that is waiting for approval.
create or replace function public.approve_roster_entry(p_roster_id uuid)
returns public.team_rosters language sql security definer set search_path = '' as $$
  select public.update_roster_entry(p_roster_id, null, null, 'active')
$$;

-- ---------------------------------------------------------------------
-- Participant access status (captain: own team only)
-- access_status: no_email | not_invited | invited | active
-- ---------------------------------------------------------------------
create or replace function public.get_team_participants(p_team_id uuid)
returns table (
  roster_id uuid, player_id uuid, full_name text, photo_url text, jersey_number int, "position" text,
  roster_status text, email text, profile_id uuid, access_status text, invitation_id uuid,
  invitation_status text, invited_at timestamptz, last_sign_in_at timestamptz, is_captain boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.require(private.is_staff() or private.is_team_captain(p_team_id), 'Not allowed');
  return query
  select r.id, pl.id, pl.full_name, pl.photo_url, r.jersey_number, r.position, r.status,
         coalesce(pp.email, pr.email), pl.profile_id,
         case when pl.profile_id is not null and u.last_sign_in_at is not null then 'active'
              when pl.profile_id is not null or i.status in ('pending', 'sent') then 'invited'
              when coalesce(pp.email, pr.email) is null then 'no_email'
              else 'not_invited' end,
         i.id, i.status, coalesce(i.sent_at, i.created_at), u.last_sign_in_at,
         exists (select 1 from public.team_captains tc where tc.team_id = r.team_id and tc.profile_id = pl.profile_id)
  from public.team_rosters r
  join public.players pl on pl.id = r.player_id
  left join public.player_private pp on pp.player_id = pl.id
  left join public.profiles pr on pr.id = pl.profile_id
  left join auth.users u on u.id = pl.profile_id
  left join lateral (select * from public.invitations iv where iv.player_id = pl.id and iv.team_id = r.team_id
                     order by iv.created_at desc limit 1) i on true
  where r.team_id = p_team_id and r.status <> 'removed'
  order by r.jersey_number nulls last, pl.full_name;
end $$;

-- Create (or re-create) an invitation for an existing roster entry.
create or replace function public.create_invitation(p_roster_id uuid, p_email text default null)
returns public.invitations language plpgsql security definer set search_path = '' as $$
declare v_r public.team_rosters; v_email text; v_inv public.invitations;
begin
  select * into v_r from public.team_rosters where id = p_roster_id;
  if not found then raise exception 'Roster entry not found'; end if;
  perform private.require(private.is_admin() or private.is_team_captain(v_r.team_id), 'Not allowed');
  if exists (select 1 from public.players where id = v_r.player_id and profile_id is not null) then
    raise exception 'This player already has an account';
  end if;
  v_email := nullif(lower(trim(coalesce(p_email, ''))), '');
  if v_email is null then select lower(email) into v_email from public.player_private where player_id = v_r.player_id; end if;
  if v_email is null then raise exception 'The player has no e-mail'; end if;
  perform private.begin_trusted('invitation created');
  insert into public.player_private (player_id, email) values (v_r.player_id, v_email)
    on conflict (player_id) do update set email = excluded.email;
  update public.invitations set status = 'revoked' where player_id = v_r.player_id and status in ('pending', 'sent');
  insert into public.invitations (tournament_id, team_id, player_id, email, invite_role, invited_by)
  values (v_r.tournament_id, v_r.team_id, v_r.player_id, v_email, 'player', auth.uid()) returning * into v_inv;
  perform private.end_trusted();
  return v_inv;
end $$;

create or replace function public.revoke_invitation(p_invitation_id uuid)
returns public.invitations language plpgsql security definer set search_path = '' as $$
declare v_inv public.invitations;
begin
  select * into v_inv from public.invitations where id = p_invitation_id for update;
  if not found then raise exception 'Invitation not found'; end if;
  perform private.require(private.is_admin() or (v_inv.team_id is not null and private.is_team_captain(v_inv.team_id)), 'Not allowed');
  update public.invitations set status = 'revoked' where id = p_invitation_id and status in ('pending', 'sent')
  returning * into v_inv;
  return v_inv;
end $$;

-- Used by the Edge Function (with the caller's JWT) to authorize sending.
create or replace function public.can_send_invitation(p_invitation_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.invitations i where i.id = p_invitation_id
                 and (i.status in ('pending', 'sent')
                      or (i.status = 'accepted' and not exists (     -- resend: account created, never activated
                            select 1 from auth.users u where u.id = i.accepted_profile_id and u.last_sign_in_at is not null)))
                 and i.expires_at > now()
                 and (private.is_admin() or (i.invite_role in ('player', 'captain') and i.team_id is not null
                                             and private.is_team_captain(i.team_id))))
$$;

-- Staff invitations (operator/admin) — admin only; e-mail sent by the Edge Function.
create or replace function public.create_staff_invitation(p_email text, p_role text)
returns public.invitations language plpgsql security definer set search_path = '' as $$
declare v_inv public.invitations;
begin
  perform private.require(private.is_admin(), 'Only administrators can invite staff');
  if p_role not in ('operator', 'admin') then raise exception 'Invalid staff role'; end if;
  insert into public.invitations (email, invite_role, invited_by) values (lower(trim(p_email)), p_role, auth.uid())
  returning * into v_inv;
  perform private.log_audit('staff.invited', 'invitation', v_inv.id, null, null, to_jsonb(v_inv));
  return v_inv;
end $$;

-- Called by the app after login (activation): links any pending invitations
-- for the authenticated e-mail. Idempotent.
create or replace function public.link_my_account()
returns integer language plpgsql security definer set search_path = '' as $$
declare v_email text;
begin
  if auth.uid() is null then raise exception 'Not authenticated' using errcode = '42501'; end if;
  select email into v_email from auth.users where id = auth.uid();
  return private.link_invitations_for(auth.uid(), v_email);
end $$;

-- ---------------------------------------------------------------------
-- Roles & captains (admin only, always audited)
-- ---------------------------------------------------------------------
create or replace function public.set_user_role(p_profile_id uuid, p_role text, p_reason text default null)
returns public.profiles language plpgsql security definer set search_path = '' as $$
declare v_p public.profiles;
begin
  perform private.require(private.is_admin(), 'Only administrators can change roles');
  if p_profile_id = auth.uid() and p_role <> 'admin' then
    raise exception 'You cannot remove your own administrator role';
  end if;
  perform private.begin_trusted(coalesce(p_reason, 'role changed'));
  update public.profiles set role = p_role where id = p_profile_id returning * into v_p;
  if not found then raise exception 'Profile not found'; end if;
  perform private.end_trusted();
  return v_p;
end $$;

create or replace function public.set_operator_permissions(p_profile_id uuid, p_permissions jsonb)
returns public.profiles language plpgsql security definer set search_path = '' as $$
declare v_p public.profiles;
begin
  perform private.require(private.is_admin(), 'Only administrators can change permissions');
  perform private.begin_trusted('permissions changed');
  update public.profiles set permissions = coalesce(p_permissions, '{}') where id = p_profile_id returning * into v_p;
  perform private.end_trusted();
  return v_p;
end $$;

create or replace function public.set_account_active(p_profile_id uuid, p_active boolean, p_reason text)
returns public.profiles language plpgsql security definer set search_path = '' as $$
declare v_p public.profiles;
begin
  perform private.require(private.is_admin(), 'Only administrators can (de)activate accounts');
  if p_profile_id = auth.uid() then raise exception 'You cannot deactivate yourself'; end if;
  perform private.begin_trusted(p_reason);
  update public.profiles set is_active = p_active where id = p_profile_id returning * into v_p;
  perform private.end_trusted();
  return v_p;
end $$;

-- Assign a captain: by existing profile, or by e-mail (creates a captain invitation).
create or replace function public.set_team_captain(
  p_team_id uuid, p_profile_id uuid default null, p_email text default null, p_primary boolean default true)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_team public.teams; v_profile uuid := p_profile_id; v_inv uuid;
begin
  perform private.require(private.is_admin(), 'Only administrators assign captains');
  select * into v_team from public.teams where id = p_team_id;
  if not found then raise exception 'Team not found'; end if;
  if v_profile is null and p_email is not null then
    select id into v_profile from public.profiles where lower(email) = lower(trim(p_email));
  end if;
  perform private.begin_trusted('captain assigned');
  if v_profile is not null then
    if p_primary then update public.team_captains set is_primary = false where team_id = p_team_id and is_primary; end if;
    insert into public.team_captains (team_id, profile_id, is_primary) values (p_team_id, v_profile, p_primary)
      on conflict (team_id, profile_id) do update set is_primary = excluded.is_primary;
    update public.profiles set role = 'captain' where id = v_profile and role = 'player';
  elsif p_email is not null then
    insert into public.invitations (tournament_id, team_id, email, invite_role, invited_by)
    values (v_team.tournament_id, p_team_id, lower(trim(p_email)), 'captain', auth.uid()) returning id into v_inv;
  else
    raise exception 'Provide a profile or an e-mail';
  end if;
  perform private.end_trusted();
  return jsonb_build_object('profile_id', v_profile, 'invitation_id', v_inv, 'needs_invite_email', v_inv is not null);
end $$;

create or replace function public.remove_team_captain(p_team_id uuid, p_profile_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.require(private.is_admin(), 'Only administrators remove captains');
  perform private.begin_trusted(p_reason);
  delete from public.team_captains where team_id = p_team_id and profile_id = p_profile_id;
  -- downgrade the global role if the user no longer captains anything
  update public.profiles set role = 'player'
   where id = p_profile_id and role = 'captain'
     and not exists (select 1 from public.team_captains where profile_id = p_profile_id);
  perform private.end_trusted();
end $$;

-- ---------------------------------------------------------------------
-- Session context for the app (routing + app state after login)
-- ---------------------------------------------------------------------
create or replace function public.get_my_context()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'profile', to_jsonb(p) - 'permissions',
    'role', p.role,
    'permissions', p.permissions,
    'home', case p.role when 'admin' then 'admin_dashboard' when 'operator' then 'admin_dashboard'
                        when 'captain' then 'captain_dashboard' else 'player_dashboard' end,
    'player', (select to_jsonb(pl) from public.players pl where pl.profile_id = p.id),
    'participations', coalesce((
      select jsonb_agg(jsonb_build_object(
               'tournament_id', t.id, 'tournament_name', t.name, 'edition', t.edition, 'tournament_status', t.status,
               'team_id', tm.id, 'team_name', tm.name, 'team_logo_url', tm.logo_url,
               'roster_id', r.id, 'jersey_number', r.jersey_number, 'position', r.position, 'roster_status', r.status)
             order by t.edition desc)
      from public.team_rosters r join public.players pl on pl.id = r.player_id
      join public.teams tm on tm.id = r.team_id join public.tournaments t on t.id = r.tournament_id
      where pl.profile_id = p.id and r.status <> 'removed'), '[]'),
    'captain_of', coalesce((
      select jsonb_agg(jsonb_build_object('team_id', tm.id, 'team_name', tm.name, 'team_logo_url', tm.logo_url,
                                          'tournament_id', t.id, 'tournament_name', t.name, 'edition', t.edition,
                                          'is_primary', tc.is_primary) order by t.edition desc)
      from public.team_captains tc join public.teams tm on tm.id = tc.team_id
      join public.tournaments t on t.id = tm.tournament_id where tc.profile_id = p.id), '[]'))
  from public.profiles p where p.id = auth.uid()
$$;

revoke execute on function private.can_manage_roster(uuid) from public, anon, authenticated;
