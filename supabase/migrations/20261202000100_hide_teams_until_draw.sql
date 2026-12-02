-- =====================================================================
-- KINGS OF THE COURT — 1200 TEAMS ARE SECRET UNTIL THE DRAW
-- Before the draw is published, nobody outside the organization can see
-- which teams (or how many) are registered: visitors see none, captains
-- and players see only their own team. Once a draw is published (or the
-- tournament is already live/finished) everything becomes visible.
-- =====================================================================

create or replace function private.teams_revealed(p_tournament_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.draws d where d.tournament_id = p_tournament_id and d.status = 'published')
      or exists (select 1 from public.tournaments t where t.id = p_tournament_id and t.status in ('live', 'completed', 'archived'))
$$;
grant execute on function private.teams_revealed(uuid) to anon, authenticated, service_role;

-- TEAMS
drop policy if exists teams_select on public.teams;
create policy teams_select on public.teams for select
  using (private.is_staff() or private.is_team_member(id)
         or (status <> 'pending' and private.can_view_tournament(tournament_id) and private.teams_revealed(tournament_id)));

-- ROSTERS & CAPTAINS
drop policy if exists team_rosters_select on public.team_rosters;
create policy team_rosters_select on public.team_rosters for select
  using (private.is_staff() or private.is_team_member(team_id)
         or (private.can_view_tournament(tournament_id) and private.teams_revealed(tournament_id)));

drop policy if exists team_captains_select on public.team_captains;
create policy team_captains_select on public.team_captains for select
  using (private.is_staff() or private.is_team_member(team_id)
         or exists (select 1 from public.teams t where t.id = team_id
                    and private.can_view_tournament(t.tournament_id) and private.teams_revealed(t.tournament_id)));

-- MATCHES / EVENTS / STANDINGS (they would reveal the teams too)
drop policy if exists matches_select on public.matches;
create policy matches_select on public.matches for select
  using (private.is_staff()
         or (is_published and private.can_view_tournament(tournament_id) and private.teams_revealed(tournament_id)));

drop policy if exists match_events_select on public.match_events;
create policy match_events_select on public.match_events for select
  using (exists (select 1 from public.matches m where m.id = match_id
                 and (private.is_staff() or (m.is_published and private.can_view_tournament(m.tournament_id)
                                             and private.teams_revealed(m.tournament_id)))));

drop policy if exists standings_select on public.standings;
create policy standings_select on public.standings for select
  using (private.is_staff() or (private.can_view_tournament(tournament_id) and private.teams_revealed(tournament_id)));

-- PLAYERS (public profile only through a visible roster)
create or replace function private.can_view_player(p_player_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.is_staff()
      or exists (select 1 from public.players pl where pl.id = p_player_id and pl.profile_id = auth.uid())
      or exists (select 1 from public.team_rosters r
                 where r.player_id = p_player_id and r.status <> 'removed'
                   and (private.is_team_member(r.team_id)
                        or (private.can_view_tournament(r.tournament_id) and private.teams_revealed(r.tournament_id))))
$$;

-- Registration page: no counts, only whether there is still room.
create or replace function public.get_registration_info(p_slug text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'tournament_id', t.id, 'name', t.name, 'edition', t.edition, 'slug', t.slug, 'venue', t.venue,
    'start_date', t.start_date, 'end_date', t.end_date, 'logo_url', t.logo_url, 'format', t.format,
    'modality', t.settings ->> 'modality',
    'registration_fee', t.registration_fee,
    'prize_amount', t.settings -> 'prize_amount',
    'open', coalesce((t.settings #>> '{registration,open}')::boolean, false) and t.status in ('draft', 'registration', 'ready'),
    'zelle', t.settings #>> '{registration,zelle}',
    'zelle_name', t.settings #>> '{registration,zelle_name}',
    'min_deposit_percent', coalesce((t.settings #>> '{registration,min_deposit_percent}')::numeric, 25),
    'instructions', t.settings #>> '{registration,instructions}',
    'max_players', coalesce((t.settings ->> 'max_players_per_team')::int, 12),
    'min_players', coalesce((t.settings ->> 'min_players_per_team')::int, 1),
    'spots_available', (select count(*) from public.teams x where x.tournament_id = t.id
                        and x.status not in ('withdrawn', 'disqualified')) < t.max_teams,
    'teams_revealed', private.teams_revealed(t.id))
  from public.tournaments t where t.slug = lower(p_slug)
$$;
revoke execute on function public.get_registration_info(text) from public;
grant execute on function public.get_registration_info(text) to anon, authenticated, service_role;
