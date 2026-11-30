-- =====================================================================
-- KINGS OF THE COURT — 0300 ROW LEVEL SECURITY
--
-- Principle: reads are opened by visibility rules; WRITES of competition
-- data (scores, events, standings, draws, audit, invitations) have NO
-- client policy at all — they only happen inside SECURITY DEFINER RPCs that
-- validate permissions and integrity on the server.
-- =====================================================================

do $$
declare t text;
begin
  foreach t in array array['profiles', 'app_settings', 'tournaments', 'clubs', 'teams', 'team_private', 'players',
                           'player_private', 'team_rosters', 'team_captains', 'tournament_rounds', 'draws',
                           'matches', 'match_events', 'standings', 'announcements', 'tournament_awards',
                           'invitations', 'roster_change_requests', 'match_reopen_requests', 'audit_logs']
  loop
    execute format('alter table public.%I enable row level security', t);
  end loop;
end $$;

-- PROFILES ------------------------------------------------------------
create policy profiles_select on public.profiles for select
  using (id = auth.uid() or private.is_staff());
create policy profiles_update_self on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());       -- role changes blocked by trigger
create policy profiles_admin_all on public.profiles for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

-- APP SETTINGS --------------------------------------------------------
create policy app_settings_select on public.app_settings for select
  using (is_public or private.is_admin());
create policy app_settings_admin on public.app_settings for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

-- TOURNAMENTS ---------------------------------------------------------
create policy tournaments_select on public.tournaments for select
  using (is_published or private.is_staff() or private.is_tournament_participant(id));
create policy tournaments_admin_insert on public.tournaments for insert to authenticated
  with check (private.is_admin());
create policy tournaments_admin_update on public.tournaments for update to authenticated
  using (private.is_admin()) with check (private.is_admin());
create policy tournaments_admin_delete on public.tournaments for delete to authenticated
  using (private.is_admin() and status in ('draft', 'archived'));

-- CLUBS ---------------------------------------------------------------
create policy clubs_select on public.clubs for select using (true);
create policy clubs_admin on public.clubs for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

-- TEAMS (public data only; contacts live in team_private) -------------
create policy teams_select on public.teams for select
  using (private.can_view_tournament(tournament_id));
create policy teams_admin on public.teams for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

create policy team_private_select on public.team_private for select to authenticated
  using (private.is_staff() or private.is_team_captain(team_id));
create policy team_private_captain_update on public.team_private for update to authenticated
  using (private.is_team_captain(team_id)) with check (private.is_team_captain(team_id));
create policy team_private_admin on public.team_private for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

-- PLAYERS -------------------------------------------------------------
create policy players_select on public.players for select
  using (private.can_view_player(id));
create policy players_update_self on public.players for update to authenticated
  using (profile_id = auth.uid()) with check (profile_id = auth.uid());   -- photo only (trigger)
create policy players_admin on public.players for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

create policy player_private_select on public.player_private for select to authenticated
  using (private.is_staff() or private.is_captain_of_player(player_id)
         or player_id = private.my_player_id());
create policy player_private_update_self on public.player_private for update to authenticated
  using (player_id = private.my_player_id()) with check (player_id = private.my_player_id());
create policy player_private_admin on public.player_private for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

-- ROSTERS & CAPTAINS --------------------------------------------------
create policy team_rosters_select on public.team_rosters for select
  using (private.can_view_tournament(tournament_id));
create policy team_rosters_admin on public.team_rosters for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

create policy team_captains_select on public.team_captains for select
  using (exists (select 1 from public.teams t where t.id = team_id and private.can_view_tournament(t.tournament_id)));
create policy team_captains_admin on public.team_captains for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

-- ROUNDS / MATCHES / EVENTS / STANDINGS -------------------------------
create policy rounds_select on public.tournament_rounds for select
  using (private.can_view_tournament(tournament_id));
create policy rounds_admin on public.tournament_rounds for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

create policy matches_select on public.matches for select
  using (private.is_staff() or (is_published and private.can_view_tournament(tournament_id)));
-- Admin may create/edit scheduling fields directly; scores/winners/bracket
-- links are locked by trigger and only change through RPCs.
create policy matches_admin on public.matches for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

create policy match_events_select on public.match_events for select
  using (exists (select 1 from public.matches m where m.id = match_id
                 and (private.is_staff() or (m.is_published and private.can_view_tournament(m.tournament_id)))));
-- no write policies: add_match_event / remove_match_event RPCs only

create policy standings_select on public.standings for select
  using (private.can_view_tournament(tournament_id));
-- no write policies: recalculated on the server only

-- DRAWS ---------------------------------------------------------------
create policy draws_select on public.draws for select
  using (private.is_staff() or (status = 'published' and private.can_view_tournament(tournament_id)));
-- no write policies: perform/confirm/publish/cancel_draw RPCs only

-- ANNOUNCEMENTS -------------------------------------------------------
create policy announcements_select on public.announcements for select
  using (
    private.is_staff()
    or (published and (
          (audience = 'public' and (tournament_id is null or private.is_tournament_public(tournament_id)))
       or (audience = 'participants' and private.is_tournament_participant(tournament_id))
       or (audience = 'captains' and private.is_tournament_captain(tournament_id))
       or (audience = 'team' and private.is_team_member(team_id)))));
create policy announcements_admin on public.announcements for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

-- AWARDS --------------------------------------------------------------
create policy awards_select on public.tournament_awards for select
  using (private.can_view_tournament(tournament_id));
create policy awards_admin on public.tournament_awards for all to authenticated
  using (private.is_admin()) with check (private.is_admin());

-- INVITATIONS (read only; created via RPC, sent via Edge Function) ----
create policy invitations_select on public.invitations for select to authenticated
  using (private.is_admin() or (team_id is not null and private.is_team_captain(team_id))
         or accepted_profile_id = auth.uid());

-- REQUESTS ------------------------------------------------------------
create policy roster_requests_select on public.roster_change_requests for select to authenticated
  using (private.is_admin() or private.is_team_captain(team_id));
-- created / reviewed through RPCs

create policy reopen_requests_select on public.match_reopen_requests for select to authenticated
  using (private.is_staff());
-- created / reviewed through RPCs

-- AUDIT ---------------------------------------------------------------
create policy audit_logs_admin_select on public.audit_logs for select to authenticated
  using (private.is_admin());
-- no write policies; immutability enforced by trigger as well
