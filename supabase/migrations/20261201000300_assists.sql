-- =====================================================================
-- KINGS OF THE COURT — 1000 ASSISTS
-- A goal can record who gave the assist. Ranking of assists + player stats.
-- =====================================================================

alter table public.match_events add column assist_player_id uuid references public.players(id) on delete set null;
create index match_events_assist_idx on public.match_events (assist_player_id) where assist_player_id is not null;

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
  if new.assist_player_id is not null then
    if new.event_type not in ('goal', 'penalty_goal') then
      raise exception 'Assists can only be recorded for goals';
    end if;
    if new.assist_player_id = new.player_id then
      raise exception 'The scorer cannot assist his own goal';
    end if;
    if not exists (select 1 from public.team_rosters r where r.team_id = new.team_id and r.player_id = new.assist_player_id
                   and r.status in ('active', 'suspended', 'inactive')) then
      raise exception 'Assist player is not in the roster of this team';
    end if;
  end if;
  return new;
end $$;

-- add_match_event with optional assist (replaces the previous signature)
drop function if exists public.add_match_event(uuid, uuid, text, uuid, int, text);
create or replace function public.add_match_event(
  p_match_id uuid, p_team_id uuid, p_event_type text, p_player_id uuid default null,
  p_minute int default null, p_description text default null, p_assist_player_id uuid default null)
returns public.match_events language plpgsql security definer set search_path = '' as $$
declare
  v_m public.matches;
  v_e public.match_events;
  v_auto boolean;
  v_home_delta int := 0; v_away_delta int := 0;
begin
  perform private.require(private.has_permission('match_events'), 'You cannot register match events');
  select * into v_m from public.matches where id = p_match_id for update;
  if not found then raise exception 'Match not found'; end if;
  if v_m.status not in ('live', 'paused') then
    raise exception 'Events can only be registered while the match is live or paused (status: %)', v_m.status;
  end if;

  insert into public.match_events (match_id, tournament_id, team_id, player_id, event_type, minute, description, created_by, assist_player_id)
  values (p_match_id, v_m.tournament_id, p_team_id, p_player_id, p_event_type, p_minute, p_description, auth.uid(), p_assist_player_id)
  returning * into v_e;

  select coalesce((settings ->> 'auto_score_from_events')::boolean, true) into v_auto
    from public.tournaments where id = v_m.tournament_id;
  if v_auto then
    if p_event_type in ('goal', 'penalty_goal') then
      if p_team_id = v_m.home_team_id then v_home_delta := 1; else v_away_delta := 1; end if;
    elsif p_event_type = 'own_goal' then
      if p_team_id = v_m.home_team_id then v_away_delta := 1; else v_home_delta := 1; end if;
    end if;
    if v_home_delta + v_away_delta > 0 then
      perform private.begin_trusted();
      update public.matches set home_score = coalesce(home_score, 0) + v_home_delta,
                                away_score = coalesce(away_score, 0) + v_away_delta
       where id = p_match_id;
      perform private.end_trusted();
    end if;
  end if;
  return v_e;
end $$;
revoke execute on function public.add_match_event(uuid, uuid, text, uuid, int, text, uuid) from public, anon;
grant execute on function public.add_match_event(uuid, uuid, text, uuid, int, text, uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------
-- Views (recreated: the column list of match_events changed)
-- ---------------------------------------------------------------------
drop view if exists public.v_player_history;
drop view if exists public.v_player_stats;
drop view if exists public.v_match_events;

create view public.v_match_events with (security_invoker = true) as
select e.*, pl.full_name as player_name, pl.photo_url as player_photo, tm.name as team_name,
       tm.short_name as team_short, tm.logo_url as team_logo,
       r.jersey_number,
       ap.full_name as assist_player_name, ar.jersey_number as assist_jersey_number
from public.match_events e
join public.teams tm on tm.id = e.team_id
left join public.players pl on pl.id = e.player_id
left join public.team_rosters r on r.player_id = e.player_id and r.team_id = e.team_id and r.status <> 'removed'
left join public.players ap on ap.id = e.assist_player_id
left join public.team_rosters ar on ar.player_id = e.assist_player_id and ar.team_id = e.team_id and ar.status <> 'removed';

create view public.v_player_stats with (security_invoker = true) as
select r.id as roster_id, r.tournament_id, r.team_id, r.player_id, r.jersey_number, r.position, r.status as roster_status,
       pl.full_name as player_name, pl.photo_url as player_photo, pl.profile_id,
       t.name as team_name, t.short_name as team_short, t.logo_url as team_logo,
       (select count(*) from public.matches m where m.status = 'completed' and r.team_id in (m.home_team_id, m.away_team_id)
          and m.finalized_at >= r.joined_at - interval '1 day') as matches_played,
       count(e.*) filter (where e.event_type in ('goal', 'penalty_goal')) as goals,
       count(e.*) filter (where e.event_type = 'own_goal') as own_goals,
       count(e.*) filter (where e.event_type = 'yellow_card') as yellow_cards,
       count(e.*) filter (where e.event_type = 'red_card') as red_cards,
       (select count(*) from public.match_events a where a.assist_player_id = r.player_id and a.team_id = r.team_id) as assists
from public.team_rosters r
join public.players pl on pl.id = r.player_id
join public.teams t on t.id = r.team_id
left join public.match_events e on e.player_id = r.player_id and e.team_id = r.team_id
where r.status <> 'removed'
group by r.id, pl.id, t.id;

create view public.v_player_history with (security_invoker = true) as
select pl.id as player_id, pl.full_name, pl.photo_url,
       count(distinct ps.tournament_id) as editions,
       array_agg(distinct ps.team_name) as teams,
       coalesce(sum(ps.matches_played), 0) as matches,
       coalesce(sum(ps.goals), 0) as goals,
       coalesce(sum(ps.assists), 0) as assists,
       coalesce(sum(ps.yellow_cards), 0) as yellow_cards,
       coalesce(sum(ps.red_cards), 0) as red_cards,
       (select count(*) from public.tournament_awards a join public.team_rosters r
          on r.team_id = a.team_id and r.player_id = pl.id and r.status <> 'removed'
        where a.award_type = 'champion') as titles
from public.players pl
join public.v_player_stats ps on ps.player_id = pl.id
group by pl.id;

create view public.v_top_assists with (security_invoker = true) as
with a as (
  select e.tournament_id, e.assist_player_id as player_id, e.team_id, count(*) as assists
  from public.match_events e join public.matches m on m.id = e.match_id
  where e.assist_player_id is not null and m.status in ('live', 'paused', 'completed')
  group by e.tournament_id, e.assist_player_id, e.team_id)
select a.tournament_id, a.player_id, a.team_id, a.assists,
       dense_rank() over (partition by a.tournament_id order by a.assists desc) as rank,
       pl.full_name as player_name, pl.photo_url as player_photo,
       t.name as team_name, t.short_name as team_short, t.logo_url as team_logo, r.jersey_number
from a
join public.players pl on pl.id = a.player_id
join public.teams t on t.id = a.team_id
left join public.team_rosters r on r.player_id = a.player_id and r.team_id = a.team_id and r.status <> 'removed';

-- Award type for the top assist provider (manual or end-of-tournament)
alter table public.tournament_awards drop constraint if exists tournament_awards_award_type_check;
alter table public.tournament_awards add constraint tournament_awards_award_type_check check (award_type in
  ('champion', 'runner_up', 'third_place', 'top_scorer', 'top_assists', 'best_player', 'best_goalkeeper', 'fair_play'));

grant select on public.v_match_events, public.v_player_stats, public.v_player_history, public.v_top_assists to anon, authenticated, service_role;
