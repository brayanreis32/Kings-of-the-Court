-- =====================================================================
-- KINGS OF THE COURT — 0700 READ MODELS (views), STORAGE, REALTIME, GRANTS
-- All views use security_invoker so the caller's RLS applies.
-- =====================================================================

-- ---------------------------------------------------------------------
-- MATCHES with teams, crests and phase (used by every match list/card)
-- ---------------------------------------------------------------------
create or replace view public.v_matches with (security_invoker = true) as
select m.*,
       r.name as round_name, r.stage_type, r.round_order,
       ht.name as home_team_name, ht.short_name as home_team_short, ht.logo_url as home_team_logo,
       awt.name as away_team_name, awt.short_name as away_team_short, awt.logo_url as away_team_logo,
       wt.name as winner_team_name,
       t.name as tournament_name, t.edition as tournament_edition, t.slug as tournament_slug
from public.matches m
join public.tournaments t on t.id = m.tournament_id
left join public.tournament_rounds r on r.id = m.round_id
left join public.teams ht on ht.id = m.home_team_id
left join public.teams awt on awt.id = m.away_team_id
left join public.teams wt on wt.id = m.winner_team_id;

create or replace view public.v_match_events with (security_invoker = true) as
select e.*, pl.full_name as player_name, pl.photo_url as player_photo, tm.name as team_name,
       tm.short_name as team_short, tm.logo_url as team_logo,
       r.jersey_number
from public.match_events e
join public.teams tm on tm.id = e.team_id
left join public.players pl on pl.id = e.player_id
left join public.team_rosters r on r.player_id = e.player_id and r.team_id = e.team_id and r.status <> 'removed';

create or replace view public.v_standings with (security_invoker = true) as
select s.id, s.tournament_id, s.team_id, s.group_name, s.position, s.played, s.wins, s.draws, s.losses,
       s.goals_for, s.goals_against, s.goal_difference, s.points, s.yellow_cards, s.red_cards,
       s.fair_play_points, s.form, s.updated_at,
       t.name as team_name, t.short_name as team_short, t.logo_url as team_logo,
       case when s.played = 0 then 0
            else round(100.0 * s.points / (s.played * coalesce((tr.settings #>> '{points,win}')::int, 3)), 1) end as efficiency
from public.standings s
join public.teams t on t.id = s.team_id
join public.tournaments tr on tr.id = s.tournament_id;

-- ---------------------------------------------------------------------
-- TOP SCORERS (live: counts events of live/paused/completed matches)
-- ---------------------------------------------------------------------
create or replace view public.v_top_scorers with (security_invoker = true) as
with goals as (
  select e.tournament_id, e.player_id, e.team_id, count(*) as goals,
         count(*) filter (where e.event_type = 'penalty_goal') as penalty_goals,
         count(distinct e.match_id) as matches_scored_in
  from public.match_events e join public.matches m on m.id = e.match_id
  where e.event_type in ('goal', 'penalty_goal') and e.player_id is not null
    and m.status in ('live', 'paused', 'completed')
  group by e.tournament_id, e.player_id, e.team_id)
select g.tournament_id, g.player_id, g.team_id, g.goals, g.penalty_goals, g.matches_scored_in,
       dense_rank() over (partition by g.tournament_id order by g.goals desc) as rank,
       pl.full_name as player_name, pl.photo_url as player_photo,
       t.name as team_name, t.short_name as team_short, t.logo_url as team_logo,
       r.jersey_number
from goals g
join public.players pl on pl.id = g.player_id
join public.teams t on t.id = g.team_id
left join public.team_rosters r on r.player_id = g.player_id and r.team_id = g.team_id and r.status <> 'removed';

-- ---------------------------------------------------------------------
-- PLAYER STATS per participation (games = completed matches of the team
-- while the player was on the roster)
-- ---------------------------------------------------------------------
create or replace view public.v_player_stats with (security_invoker = true) as
select r.id as roster_id, r.tournament_id, r.team_id, r.player_id, r.jersey_number, r.position, r.status as roster_status,
       pl.full_name as player_name, pl.photo_url as player_photo, pl.profile_id,
       t.name as team_name, t.short_name as team_short, t.logo_url as team_logo,
       (select count(*) from public.matches m where m.status = 'completed' and r.team_id in (m.home_team_id, m.away_team_id)
          and m.finalized_at >= r.joined_at - interval '1 day') as matches_played,
       count(e.*) filter (where e.event_type in ('goal', 'penalty_goal')) as goals,
       count(e.*) filter (where e.event_type = 'own_goal') as own_goals,
       count(e.*) filter (where e.event_type = 'yellow_card') as yellow_cards,
       count(e.*) filter (where e.event_type = 'red_card') as red_cards
from public.team_rosters r
join public.players pl on pl.id = r.player_id
join public.teams t on t.id = r.team_id
left join public.match_events e on e.player_id = r.player_id and e.team_id = r.team_id
where r.status <> 'removed'
group by r.id, pl.id, t.id;

-- ---------------------------------------------------------------------
-- TEAM STATS (every stage, including knockout)
-- ---------------------------------------------------------------------
create or replace view public.v_team_stats with (security_invoker = true) as
with per_team as (
  select m.tournament_id, m.home_team_id as team_id, m.home_score as gf, m.away_score as ga, m.winner_team_id
  from public.matches m where m.status = 'completed'
  union all
  select m.tournament_id, m.away_team_id, m.away_score, m.home_score, m.winner_team_id
  from public.matches m where m.status = 'completed')
select t.id as team_id, t.tournament_id, t.name as team_name, t.short_name as team_short, t.logo_url as team_logo,
       t.club_id, t.group_name,
       count(p.*) as played,
       count(p.*) filter (where p.gf > p.ga or (p.gf = p.ga and p.winner_team_id = t.id)) as wins,
       count(p.*) filter (where p.gf = p.ga and p.winner_team_id is null) as draws,
       count(p.*) filter (where p.gf < p.ga or (p.gf = p.ga and p.winner_team_id is not null and p.winner_team_id <> t.id)) as losses,
       coalesce(sum(p.gf), 0) as goals_for,
       coalesce(sum(p.ga), 0) as goals_against,
       coalesce(sum(p.gf - p.ga), 0) as goal_difference,
       coalesce((select s.points from public.standings s where s.team_id = t.id), 0) as points,
       case when count(p.*) = 0 then 0 else
         round(100.0 * (3 * count(p.*) filter (where p.gf > p.ga) + count(p.*) filter (where p.gf = p.ga)) / (3 * count(p.*)), 1)
       end as efficiency,
       (select count(*) from public.match_events e where e.team_id = t.id and e.event_type = 'yellow_card') as yellow_cards,
       (select count(*) from public.match_events e where e.team_id = t.id and e.event_type = 'red_card') as red_cards,
       exists (select 1 from public.matches m where m.status = 'completed' and m.stage = 'knockout'
               and t.id in (m.home_team_id, m.away_team_id) and m.winner_team_id <> t.id) as eliminated
from public.teams t
left join per_team p on p.team_id = t.id
group by t.id;

-- ---------------------------------------------------------------------
-- TOURNAMENT STATS + ADMIN DASHBOARD
-- ---------------------------------------------------------------------
create or replace view public.v_tournament_stats with (security_invoker = true) as
select t.id as tournament_id, t.name, t.edition, t.status, t.format,
       (select count(*) from public.teams x where x.tournament_id = t.id and x.status <> 'withdrawn') as teams,
       (select count(*) from public.team_rosters x where x.tournament_id = t.id and x.status <> 'removed') as players,
       (select count(*) from public.matches m where m.tournament_id = t.id and m.status <> 'cancelled') as total_matches,
       (select count(*) from public.matches m where m.tournament_id = t.id and m.status = 'completed') as completed_matches,
       (select count(*) from public.matches m where m.tournament_id = t.id and m.status in ('scheduled', 'postponed')) as pending_matches,
       (select count(*) from public.matches m where m.tournament_id = t.id and m.status in ('live', 'paused')) as live_matches,
       (select coalesce(sum(m.home_score + m.away_score), 0) from public.matches m where m.tournament_id = t.id and m.status = 'completed') as total_goals,
       (select round(coalesce(avg(m.home_score + m.away_score), 0), 2) from public.matches m where m.tournament_id = t.id and m.status = 'completed') as avg_goals,
       (select count(*) from public.match_events e where e.tournament_id = t.id and e.event_type = 'yellow_card') as yellow_cards,
       (select count(*) from public.match_events e where e.tournament_id = t.id and e.event_type = 'red_card') as red_cards
from public.tournaments t;

create or replace view public.v_admin_dashboard with (security_invoker = true) as
select
  (select count(*) from public.tournaments) as total_tournaments,
  (select id from public.tournaments where status = 'live' order by start_date desc nulls last limit 1) as active_tournament_id,
  (select name from public.tournaments where status = 'live' order by start_date desc nulls last limit 1) as active_tournament_name,
  (select count(*) from public.teams) as total_teams,
  (select count(*) from public.players) as total_players,
  (select count(*) from public.matches where status = 'scheduled') as scheduled_matches,
  (select count(*) from public.matches where status = 'completed') as completed_matches,
  (select count(*) from public.matches where status in ('scheduled', 'postponed', 'live', 'paused')) as pending_matches,
  (select coalesce(sum(home_score + away_score), 0) from public.matches where status = 'completed') as total_goals,
  (select count(*) from public.match_reopen_requests where status = 'pending') as pending_reopen_requests,
  (select count(*) from public.roster_change_requests where status = 'pending') as pending_roster_requests;

-- ---------------------------------------------------------------------
-- CHAMPION PAGE + HISTORY
-- ---------------------------------------------------------------------
create or replace view public.v_tournament_champions with (security_invoker = true) as
select t.id as tournament_id, t.name, t.edition, t.slug, extract(year from coalesce(t.end_date, t.start_date, t.created_at::date))::int as year,
       t.status, t.format, t.logo_url, t.banner_url,
       ch.id as champion_team_id, ch.name as champion_name, ch.logo_url as champion_logo,
       ru.id as runner_up_team_id, ru.name as runner_up_name, ru.logo_url as runner_up_logo,
       f.id as final_match_id, f.home_team_id as final_home_team_id, f.home_score as final_home_score,
       f.away_score as final_away_score, f.home_penalties as final_home_penalties, f.away_penalties as final_away_penalties,
       ts.player_id as top_scorer_player_id, tsp.full_name as top_scorer_name, tsp.photo_url as top_scorer_photo, ts.value as top_scorer_goals,
       bp.player_id as best_player_id, bpp.full_name as best_player_name, bpp.photo_url as best_player_photo,
       bg.player_id as best_goalkeeper_id, bgp.full_name as best_goalkeeper_name, bgp.photo_url as best_goalkeeper_photo,
       (select count(*) from public.teams x where x.tournament_id = t.id and x.status <> 'withdrawn') as team_count
from public.tournaments t
left join public.tournament_awards a_ch on a_ch.tournament_id = t.id and a_ch.award_type = 'champion'
left join public.teams ch on ch.id = a_ch.team_id
left join public.tournament_awards a_ru on a_ru.tournament_id = t.id and a_ru.award_type = 'runner_up'
left join public.teams ru on ru.id = a_ru.team_id
left join lateral (select m.* from public.matches m join public.tournament_rounds r on r.id = m.round_id
                   where m.tournament_id = t.id and r.stage_type = 'final' order by r.round_order desc limit 1) f on true
left join public.tournament_awards ts on ts.tournament_id = t.id and ts.award_type = 'top_scorer'
left join public.players tsp on tsp.id = ts.player_id
left join public.tournament_awards bp on bp.tournament_id = t.id and bp.award_type = 'best_player'
left join public.players bpp on bpp.id = bp.player_id
left join public.tournament_awards bg on bg.tournament_id = t.id and bg.award_type = 'best_goalkeeper'
left join public.players bgp on bgp.id = bg.player_id;

create or replace view public.v_club_history with (security_invoker = true) as
select c.id as club_id, c.name, c.logo_url,
       count(distinct t.tournament_id) as editions,
       count(distinct a.tournament_id) filter (where a.award_type = 'champion') as titles,
       count(distinct a.tournament_id) filter (where a.award_type in ('champion', 'runner_up')) as finals,
       coalesce(sum(ts.wins), 0) as wins,
       coalesce(sum(ts.played), 0) as played,
       coalesce(sum(ts.goals_for), 0) as goals
from public.clubs c
join public.teams t on t.club_id = c.id
left join public.tournament_awards a on a.team_id = t.id
left join public.v_team_stats ts on ts.team_id = t.id
group by c.id;

create or replace view public.v_player_history with (security_invoker = true) as
select pl.id as player_id, pl.full_name, pl.photo_url,
       count(distinct ps.tournament_id) as editions,
       array_agg(distinct ps.team_name) as teams,
       coalesce(sum(ps.matches_played), 0) as matches,
       coalesce(sum(ps.goals), 0) as goals,
       coalesce(sum(ps.yellow_cards), 0) as yellow_cards,
       coalesce(sum(ps.red_cards), 0) as red_cards,
       (select count(*) from public.tournament_awards a join public.team_rosters r
          on r.team_id = a.team_id and r.player_id = pl.id and r.status <> 'removed'
        where a.award_type = 'champion') as titles
from public.players pl
join public.v_player_stats ps on ps.player_id = pl.id
group by pl.id;

-- Personal feed for the logged-in participant (captain/player)
create or replace view public.v_my_announcements with (security_invoker = true) as
select a.* from public.announcements a
where a.published;

-- ---------------------------------------------------------------------
-- STORAGE buckets + policies
-- Path conventions (first folder = owning entity id):
--   tournament-logos/{tournament_id}/logo.png
--   tournament-banners/{tournament_id}/banner.jpg
--   team-logos/{team_id}/crest.png
--   player-photos/{player_id}/photo.jpg
--   documents/{tournament_id}/regulamento.pdf   (private bucket)
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('tournament-logos',   'tournament-logos',   true,  2097152, array['image/png', 'image/jpeg', 'image/webp', 'image/svg+xml']),
  ('tournament-banners', 'tournament-banners', true,  5242880, array['image/png', 'image/jpeg', 'image/webp']),
  ('team-logos',         'team-logos',         true,  2097152, array['image/png', 'image/jpeg', 'image/webp', 'image/svg+xml']),
  ('player-photos',      'player-photos',      true,  3145728, array['image/png', 'image/jpeg', 'image/webp']),
  ('documents',          'documents',          false, 10485760, array['application/pdf', 'image/png', 'image/jpeg'])
on conflict (id) do update set public = excluded.public, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create policy kotc_public_media_read on storage.objects for select
  using (bucket_id in ('tournament-logos', 'tournament-banners', 'team-logos', 'player-photos'));

create policy kotc_tournament_media_write on storage.objects for insert to authenticated
  with check (bucket_id in ('tournament-logos', 'tournament-banners') and private.is_admin()
              and exists (select 1 from public.tournaments t where t.id = private.try_uuid((storage.foldername(name))[1])));
create policy kotc_tournament_media_update on storage.objects for update to authenticated
  using (bucket_id in ('tournament-logos', 'tournament-banners') and private.is_admin());
create policy kotc_tournament_media_delete on storage.objects for delete to authenticated
  using (bucket_id in ('tournament-logos', 'tournament-banners') and private.is_admin());

create policy kotc_team_logo_write on storage.objects for insert to authenticated
  with check (bucket_id = 'team-logos' and private.is_admin()
              and exists (select 1 from public.teams t where t.id = private.try_uuid((storage.foldername(name))[1])));
create policy kotc_team_logo_update on storage.objects for update to authenticated
  using (bucket_id = 'team-logos' and private.is_admin());
create policy kotc_team_logo_delete on storage.objects for delete to authenticated
  using (bucket_id = 'team-logos' and private.is_admin());

-- player photos: admin, the player himself, or a captain of his team
create policy kotc_player_photo_write on storage.objects for insert to authenticated
  with check (bucket_id = 'player-photos'
              and exists (select 1 from public.players p where p.id = private.try_uuid((storage.foldername(name))[1]))
              and (private.is_admin()
                   or private.try_uuid((storage.foldername(name))[1]) = private.my_player_id()
                   or private.is_captain_of_player(private.try_uuid((storage.foldername(name))[1]))));
create policy kotc_player_photo_update on storage.objects for update to authenticated
  using (bucket_id = 'player-photos'
         and (private.is_admin()
              or private.try_uuid((storage.foldername(name))[1]) = private.my_player_id()
              or private.is_captain_of_player(private.try_uuid((storage.foldername(name))[1]))));
create policy kotc_player_photo_delete on storage.objects for delete to authenticated
  using (bucket_id = 'player-photos'
         and (private.is_admin() or private.try_uuid((storage.foldername(name))[1]) = private.my_player_id()));

create policy kotc_documents_read on storage.objects for select
  using (bucket_id = 'documents' and private.can_view_tournament(private.try_uuid((storage.foldername(name))[1])));
create policy kotc_documents_write on storage.objects for insert to authenticated
  with check (bucket_id = 'documents' and private.is_admin()
              and exists (select 1 from public.tournaments t where t.id = private.try_uuid((storage.foldername(name))[1])));
create policy kotc_documents_update on storage.objects for update to authenticated
  using (bucket_id = 'documents' and private.is_admin());
create policy kotc_documents_delete on storage.objects for delete to authenticated
  using (bucket_id = 'documents' and private.is_admin());

-- ---------------------------------------------------------------------
-- REALTIME — clients subscribe to postgres_changes on these tables
-- (RLS is applied to every change delivered).
-- ---------------------------------------------------------------------
alter table public.matches replica identity full;
alter table public.match_events replica identity full;
alter table public.standings replica identity full;
do $$
declare t text;
begin
  foreach t in array array['matches', 'match_events', 'standings', 'draws', 'announcements',
                           'team_rosters', 'teams', 'tournaments', 'tournament_awards']
  loop
    if not exists (select 1 from pg_publication_tables
                   where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- API GRANTS
-- Public RPCs: callable by signed-in users only (each checks permissions).
-- Anonymous visitors only read tables/views through RLS.
-- ---------------------------------------------------------------------
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f'
  loop
    execute format('revoke execute on function %s from public, anon', f.sig);
    execute format('grant execute on function %s to authenticated, service_role', f.sig);
  end loop;
end $$;
grant execute on function public.get_unresolved_ties(uuid) to anon;

revoke all on public.audit_logs from anon;
revoke insert, update, delete, truncate on public.audit_logs, public.standings, public.draws,
  public.match_events, public.invitations, public.match_reopen_requests, public.roster_change_requests
  from anon, authenticated;
