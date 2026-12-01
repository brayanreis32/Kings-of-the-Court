-- =====================================================================
-- KINGS OF THE COURT — 0400 COMPETITION ENGINE
-- Standings & tie-breakers, bracket and fixture generation, draws,
-- automatic calendar. Public RPCs live in `public` (exposed to the API,
-- executable by `authenticated` only); building blocks live in `private`.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Small utilities
-- ---------------------------------------------------------------------
create or replace function private.setting_int(p_settings jsonb, p_path text[], p_default int)
returns int language sql immutable as $$
  select coalesce(nullif(p_settings #>> p_path, '')::int, p_default)
$$;

-- Shuffle using gen_random_uuid() (cryptographically strong v4 UUIDs).
create or replace function private.shuffle_uuids(p_ids uuid[])
returns uuid[] language sql volatile as $$
  select coalesce(array_agg(x order by gen_random_uuid()), '{}') from unnest(p_ids) as x
$$;

-- Standard tournament seeding order: 2 -> {1,2}; 4 -> {1,4,2,3}; 8 -> {1,8,4,5,2,7,3,6}
create or replace function private.seed_positions(p_size int)
returns int[] language plpgsql immutable as $$
declare
  v_arr int[] := array[1, 2];
  v_new int[];
  v_len int;
  s int;
begin
  if p_size < 2 then return array[1]; end if;
  while array_length(v_arr, 1) < p_size loop
    v_len := array_length(v_arr, 1);
    v_new := '{}';
    foreach s in array v_arr loop
      v_new := v_new || s || (2 * v_len + 1 - s);
    end loop;
    v_arr := v_new;
  end loop;
  return v_arr;
end $$;

create or replace function private.knockout_round_label(p_teams int, out o_name text, out o_stage text)
language plpgsql immutable as $$
begin
  case p_teams
    when 2 then o_name := 'Final'; o_stage := 'final';
    when 4 then o_name := 'Semifinal'; o_stage := 'semifinal';
    when 8 then o_name := 'Quartas de final'; o_stage := 'quarterfinal';
    when 16 then o_name := 'Oitavas de final'; o_stage := 'round_of_16';
    when 32 then o_name := '16 avos de final'; o_stage := 'round_of_32';
    when 64 then o_name := '32 avos de final'; o_stage := 'round_of_64';
    else o_name := 'Fase de ' || p_teams; o_stage := 'knockout';
  end case;
end $$;

create or replace function private.get_or_create_round(p_tournament uuid, p_name text, p_stage text, p_order int)
returns uuid language plpgsql as $$
declare v_id uuid;
begin
  select id into v_id from public.tournament_rounds where tournament_id = p_tournament and round_order = p_order;
  if v_id is null then
    insert into public.tournament_rounds (tournament_id, name, stage_type, round_order)
    values (p_tournament, p_name, p_stage, p_order) returning id into v_id;
  end if;
  return v_id;
end $$;

-- Assign sequential numbers to new (unnumbered) matches and refresh the
-- "Vencedor Jogo N" placeholders for TBD slots.
create or replace function private.number_and_label_matches(p_tournament uuid)
returns void language plpgsql as $$
begin
  with base as (select coalesce(max(match_number), 0) as n from public.matches where tournament_id = p_tournament),
  ordered as (
    select m.id, row_number() over (order by r.round_order nulls last, m.group_name nulls first,
                                             m.bracket_position nulls last, m.created_at, m.id) as rn
    from public.matches m left join public.tournament_rounds r on r.id = m.round_id
    where m.tournament_id = p_tournament and m.match_number is null)
  update public.matches m set match_number = base.n + o.rn from ordered o, base where m.id = o.id;

  update public.matches m set
    home_source = case when m.home_team_id is null then (
        select case when f.next_match_id = m.id and f.next_match_slot = 'home' then 'Vencedor Jogo ' || f.match_number
                    else 'Perdedor Jogo ' || f.match_number end
        from public.matches f
        where (f.next_match_id = m.id and f.next_match_slot = 'home')
           or (f.loser_next_match_id = m.id and f.loser_next_match_slot = 'home')
        limit 1) else m.home_source end,
    away_source = case when m.away_team_id is null then (
        select case when f.next_match_id = m.id and f.next_match_slot = 'away' then 'Vencedor Jogo ' || f.match_number
                    else 'Perdedor Jogo ' || f.match_number end
        from public.matches f
        where (f.next_match_id = m.id and f.next_match_slot = 'away')
           or (f.loser_next_match_id = m.id and f.loser_next_match_slot = 'away')
        limit 1) else m.away_source end
  where m.tournament_id = p_tournament and m.stage = 'knockout' and m.status <> 'completed';
end $$;

-- ---------------------------------------------------------------------
-- KNOCKOUT BRACKET
-- p_team_ids is in SEED order (index 1 = seed 1). When the number of
-- teams is not a power of two the top seeds receive byes and enter
-- directly in the second round; the first round becomes "Preliminar".
-- Example, 10 teams: 2 preliminary matches (seeds 7-10), seeds 1-6 go
-- straight to the quarter-finals.
-- ---------------------------------------------------------------------
create or replace function private.build_knockout(
  p_tournament uuid, p_team_ids uuid[], p_draw_id uuid default null,
  p_third_place boolean default false, p_source_labels text[] default null)
returns int language plpgsql as $$
declare
  n int := coalesce(array_length(p_team_ids, 1), 0);
  v_size int;
  v_rounds int;
  v_pos int[];
  v_base int;
  r int; k int; v_slots int;
  v_map jsonb := '{}';    -- "r:k" -> match id
  v_label record;
  v_round_id uuid;
  v_third_round uuid;
  v_third_match uuid;
  v_home uuid; v_away uuid;
  v_seed_h int; v_seed_a int;
  v_match uuid;
  v_next uuid;
  v_order int;
  v_has_byes boolean;
  v_created int := 0;
begin
  if n < 2 then raise exception 'A knockout needs at least 2 teams'; end if;
  v_size := 1;
  while v_size < n loop v_size := v_size * 2; end loop;
  v_rounds := round(log(2, v_size))::int;
  v_has_byes := v_size > n;
  v_pos := private.seed_positions(v_size);
  select coalesce(max(round_order), 0) into v_base from public.tournament_rounds where tournament_id = p_tournament;

  -- 1) create rounds and empty match slots, last round first so links exist
  for r in reverse v_rounds..1 loop
    v_slots := v_size / (2 ^ r)::int;
    select * into v_label from private.knockout_round_label(v_size / (2 ^ (r - 1))::int);
    if r = 1 and v_has_byes then
      v_label.o_name := 'Preliminar'; v_label.o_stage := 'preliminary';
    end if;
    v_order := v_base + r;
    if p_third_place and r = v_rounds and v_rounds >= 2 then
      v_order := v_base + r + 1;            -- final after the 3rd-place match
    end if;
    v_round_id := private.get_or_create_round(p_tournament, v_label.o_name, v_label.o_stage, v_order);

    for k in 1..v_slots loop
      if r = 1 then
        v_seed_h := v_pos[2 * k - 1];
        v_seed_a := v_pos[2 * k];
        if v_seed_a > n or v_seed_h > n then
          continue;     -- bye: handled when filling round 2
        end if;
      end if;
      v_next := case when r < v_rounds then (v_map ->> ((r + 1) || ':' || ((k + 1) / 2)))::uuid end;
      insert into public.matches (tournament_id, round_id, draw_id, stage, bracket_position,
                                  next_match_id, next_match_slot)
      values (p_tournament, v_round_id, p_draw_id, 'knockout', k,
              v_next, case when v_next is not null then case when k % 2 = 1 then 'home' else 'away' end end)
      returning id into v_match;
      v_map := v_map || jsonb_build_object(r || ':' || k, v_match);
      v_created := v_created + 1;
    end loop;
  end loop;

  -- 2) place teams: real first-round pairs, byes go straight to round 2
  for k in 1..(v_size / 2) loop
    v_seed_h := v_pos[2 * k - 1];
    v_seed_a := v_pos[2 * k];
    v_home := case when v_seed_h <= n then p_team_ids[v_seed_h] end;
    v_away := case when v_seed_a <= n then p_team_ids[v_seed_a] end;
    if v_home is not null and v_away is not null then
      update public.matches set home_team_id = v_home, away_team_id = v_away,
        home_source = case when p_source_labels is not null then p_source_labels[v_seed_h] end,
        away_source = case when p_source_labels is not null then p_source_labels[v_seed_a] end
      where id = (v_map ->> ('1:' || k))::uuid;
    else
      v_match := (v_map ->> ('2:' || ((k + 1) / 2)))::uuid;
      if k % 2 = 1 then
        update public.matches set home_team_id = coalesce(v_home, v_away),
          home_source = case when p_source_labels is not null then p_source_labels[least(v_seed_h, v_seed_a)] end
        where id = v_match;
      else
        update public.matches set away_team_id = coalesce(v_home, v_away),
          away_source = case when p_source_labels is not null then p_source_labels[least(v_seed_h, v_seed_a)] end
        where id = v_match;
      end if;
    end if;
  end loop;

  -- 3) optional third-place match fed by the semi-final losers
  if p_third_place and v_rounds >= 2 then
    v_third_round := private.get_or_create_round(p_tournament, 'Disputa de 3º lugar', 'third_place', v_base + v_rounds);
    insert into public.matches (tournament_id, round_id, draw_id, stage, bracket_position)
    values (p_tournament, v_third_round, p_draw_id, 'knockout', 1) returning id into v_third_match;
    update public.matches set loser_next_match_id = v_third_match, loser_next_match_slot = 'home'
      where id = (v_map ->> ((v_rounds - 1) || ':1'))::uuid;
    update public.matches set loser_next_match_id = v_third_match, loser_next_match_slot = 'away'
      where id = (v_map ->> ((v_rounds - 1) || ':2'))::uuid;
    v_created := v_created + 1;
  end if;

  perform private.number_and_label_matches(p_tournament);
  return v_created;
end $$;

-- ---------------------------------------------------------------------
-- ROUND ROBIN (circle method). Rounds are shared by order so every group
-- plays "Rodada 1" together.
-- ---------------------------------------------------------------------
create or replace function private.build_round_robin(
  p_tournament uuid, p_team_ids uuid[], p_stage text, p_group text default null,
  p_draw_id uuid default null, p_double boolean default false, p_round_start int default 1)
returns int language plpgsql as $$
declare
  v_teams uuid[] := p_team_ids;
  n int;
  v_rounds int;
  r int; i int; leg int;
  v_home uuid; v_away uuid; v_tmp uuid;
  v_round uuid;
  v_created int := 0;
  v_rot uuid[];
begin
  if coalesce(array_length(v_teams, 1), 0) < 2 then raise exception 'A round robin needs at least 2 teams'; end if;
  if array_length(v_teams, 1) % 2 = 1 then v_teams := v_teams || null::uuid; end if;
  n := array_length(v_teams, 1);
  v_rounds := n - 1;

  for leg in 0..(case when p_double then 1 else 0 end) loop
    v_rot := v_teams;
    for r in 1..v_rounds loop
      v_round := private.get_or_create_round(p_tournament, 'Rodada ' || (leg * v_rounds + r),
                                              case when p_stage = 'group' then 'group' else 'league' end,
                                              p_round_start + leg * v_rounds + r - 1);
      for i in 1..(n / 2) loop
        v_home := v_rot[i];
        v_away := v_rot[n + 1 - i];
        if v_home is null or v_away is null then continue; end if;
        if (i = 1 and r % 2 = 0) or leg = 1 then          -- balance home/away
          v_tmp := v_home; v_home := v_away; v_away := v_tmp;
        end if;
        if leg = 1 and i = 1 and r % 2 = 0 then
          v_tmp := v_home; v_home := v_away; v_away := v_tmp;
        end if;
        insert into public.matches (tournament_id, round_id, draw_id, stage, group_name, bracket_position,
                                    home_team_id, away_team_id)
        values (p_tournament, v_round, p_draw_id, p_stage, p_group, i, v_home, v_away);
        v_created := v_created + 1;
      end loop;
      -- rotate all but the first element clockwise
      v_rot := array[v_rot[1]] || array[v_rot[n]] || v_rot[2:n - 1];
    end loop;
  end loop;
  return v_created;
end $$;

-- ---------------------------------------------------------------------
-- STANDINGS with configurable tie-breakers
-- Criteria (settings.tiebreakers, in order): points, wins, goal_difference,
-- goals_for, goals_against (fewer is better), head_to_head,
-- head_to_head_goal_difference, fair_play (fewer card points is better),
-- draw_lot (manual order set by admin via set_draw_lot_order).
-- ---------------------------------------------------------------------
create or replace function private.recalculate_standings(p_tournament uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_t public.tournaments;
  v_win int; v_draw int; v_loss int; v_y int; v_r int;
  v_all_stages boolean;
  v_crit text;
  v_tb text[];
begin
  select * into v_t from public.tournaments where id = p_tournament for update;
  if not found then raise exception 'Tournament not found'; end if;
  v_win := private.setting_int(v_t.settings, '{points,win}', 3);
  v_draw := private.setting_int(v_t.settings, '{points,draw}', 1);
  v_loss := private.setting_int(v_t.settings, '{points,loss}', 0);
  v_y := private.setting_int(v_t.settings, '{fair_play,yellow}', 1);
  v_r := private.setting_int(v_t.settings, '{fair_play,red}', 3);
  v_all_stages := v_t.format = 'knockout';  -- knockout-only: general table over every match
  select coalesce(array_agg(x), array['points', 'wins', 'goal_difference', 'goals_for', 'head_to_head', 'fair_play', 'draw_lot'])
    into v_tb from jsonb_array_elements_text(v_t.settings -> 'tiebreakers') x;

  perform private.begin_trusted();

  delete from public.standings s where s.tournament_id = p_tournament
    and not exists (select 1 from public.teams t where t.id = s.team_id and t.status <> 'withdrawn');

  with scope as (
    select m.* from public.matches m
    where m.tournament_id = p_tournament and m.status = 'completed'
      and (v_all_stages or m.stage in ('league', 'group'))),
  per_team as (
    select s.id as match_id, s.home_team_id as team_id, s.home_score as gf, s.away_score as ga,
           coalesce(s.finalized_at, s.scheduled_at) as at from scope s
    union all
    select s.id, s.away_team_id, s.away_score, s.home_score, coalesce(s.finalized_at, s.scheduled_at) from scope s),
  agg as (
    select team_id, count(*) as played,
           count(*) filter (where gf > ga) as wins,
           count(*) filter (where gf = ga) as draws,
           count(*) filter (where gf < ga) as losses,
           sum(gf) as gf, sum(ga) as ga,
           (array_agg(case when gf > ga then 'W' when gf = ga then 'D' else 'L' end order by at desc))[1:5] as form
    from per_team group by team_id),
  cards as (
    select e.team_id,
           count(*) filter (where e.event_type = 'yellow_card') as y,
           count(*) filter (where e.event_type = 'red_card') as r
    from public.match_events e join scope s on s.id = e.match_id
    group by e.team_id)
  insert into public.standings as st (tournament_id, team_id, group_name, played, wins, draws, losses,
                                      goals_for, goals_against, goal_difference, points,
                                      yellow_cards, red_cards, fair_play_points, form, sort_key, updated_at)
  select p_tournament, t.id, t.group_name,
         coalesce(a.played, 0), coalesce(a.wins, 0), coalesce(a.draws, 0), coalesce(a.losses, 0),
         coalesce(a.gf, 0), coalesce(a.ga, 0), coalesce(a.gf, 0) - coalesce(a.ga, 0),
         coalesce(a.wins, 0) * v_win + coalesce(a.draws, 0) * v_draw + coalesce(a.losses, 0) * v_loss,
         coalesce(c.y, 0), coalesce(c.r, 0), coalesce(c.y, 0) * v_y + coalesce(c.r, 0) * v_r,
         coalesce(a.form, '{}'), '{}', now()
  from public.teams t
  left join agg a on a.team_id = t.id
  left join cards c on c.team_id = t.id
  where t.tournament_id = p_tournament and t.status <> 'withdrawn'
  on conflict (tournament_id, team_id) do update set
    group_name = excluded.group_name, played = excluded.played, wins = excluded.wins, draws = excluded.draws,
    losses = excluded.losses, goals_for = excluded.goals_for, goals_against = excluded.goals_against,
    goal_difference = excluded.goal_difference, points = excluded.points, yellow_cards = excluded.yellow_cards,
    red_cards = excluded.red_cards, fair_play_points = excluded.fair_play_points, form = excluded.form,
    sort_key = '{}', updated_at = now();

  -- Build the lexicographic sort key, criterion by criterion. Head-to-head
  -- only compares teams that are STILL tied on every previous criterion.
  foreach v_crit in array v_tb loop
    if v_crit = 'points' then
      update public.standings set sort_key = sort_key || points::numeric where tournament_id = p_tournament;
    elsif v_crit = 'wins' then
      update public.standings set sort_key = sort_key || wins::numeric where tournament_id = p_tournament;
    elsif v_crit = 'goal_difference' then
      update public.standings set sort_key = sort_key || goal_difference::numeric where tournament_id = p_tournament;
    elsif v_crit = 'goals_for' then
      update public.standings set sort_key = sort_key || goals_for::numeric where tournament_id = p_tournament;
    elsif v_crit = 'goals_against' then
      update public.standings set sort_key = sort_key || (-goals_against)::numeric where tournament_id = p_tournament;
    elsif v_crit = 'fair_play' then
      update public.standings set sort_key = sort_key || (-fair_play_points)::numeric where tournament_id = p_tournament;
    elsif v_crit = 'draw_lot' then
      update public.standings set sort_key = sort_key || (-coalesce(lot_order, 999))::numeric where tournament_id = p_tournament;
    elsif v_crit in ('head_to_head', 'head_to_head_goal_difference') then
      update public.standings s set sort_key = s.sort_key || coalesce((
        select sum(case
                 when v_crit = 'head_to_head_goal_difference' then
                   case when m.home_team_id = s.team_id then m.home_score - m.away_score else m.away_score - m.home_score end
                 when (m.home_team_id = s.team_id and m.home_score > m.away_score)
                   or (m.away_team_id = s.team_id and m.away_score > m.home_score) then v_win
                 when m.home_score = m.away_score then v_draw
                 else v_loss end)
        from public.matches m
        join public.standings o on o.tournament_id = s.tournament_id and o.team_id <> s.team_id
                               and o.group_name is not distinct from s.group_name and o.sort_key = s.sort_key
        where m.tournament_id = s.tournament_id and m.status = 'completed'
          and (v_all_stages or m.stage in ('league', 'group'))
          and ((m.home_team_id = s.team_id and m.away_team_id = o.team_id)
            or (m.away_team_id = s.team_id and m.home_team_id = o.team_id))), 0)::numeric
      where s.tournament_id = p_tournament;
    end if;
  end loop;

  with ranked as (
    select s.id, row_number() over (partition by s.group_name order by s.sort_key desc, t.name) as pos
    from public.standings s join public.teams t on t.id = s.team_id
    where s.tournament_id = p_tournament)
  update public.standings s set position = r.pos from ranked r where s.id = r.id;

  perform private.end_trusted();
end $$;

-- ---------------------------------------------------------------------
-- PUBLIC RPC: standings maintenance / tie validation
-- ---------------------------------------------------------------------
create or replace function public.recalculate_standings(p_tournament_id uuid)
returns setof public.standings language plpgsql security definer set search_path = '' as $$
begin
  perform private.require(private.is_staff(), 'Only staff can recalculate standings');
  perform private.recalculate_standings(p_tournament_id);
  perform private.log_audit('standings.recalculated', 'tournament', p_tournament_id, p_tournament_id);
  return query select * from public.standings where tournament_id = p_tournament_id order by group_name nulls first, position;
end $$;

-- Teams whose full tie-break key is identical (need a draw lot).
create or replace function public.get_unresolved_ties(p_tournament_id uuid)
returns table (group_name text, sort_key numeric[], team_ids uuid[], team_names text[])
language sql stable security definer set search_path = '' as $$
  select s.group_name, s.sort_key, array_agg(s.team_id order by t.name), array_agg(t.name order by t.name)
  from public.standings s join public.teams t on t.id = s.team_id
  where s.tournament_id = p_tournament_id and private.can_view_tournament(p_tournament_id)
  group by s.group_name, s.sort_key
  having count(*) > 1
$$;

-- Record the result of a physical draw lot between tied teams (ordered best first).
create or replace function public.set_draw_lot_order(p_tournament_id uuid, p_team_ids uuid[], p_reason text)
returns setof public.standings language plpgsql security definer set search_path = '' as $$
declare i int;
begin
  perform private.require(private.is_admin(), 'Only administrators can record a draw lot');
  perform private.require(length(trim(coalesce(p_reason, ''))) >= 5, 'A reason is required');
  perform private.begin_trusted(p_reason);
  for i in 1..coalesce(array_length(p_team_ids, 1), 0) loop
    update public.standings set lot_order = i where tournament_id = p_tournament_id and team_id = p_team_ids[i];
  end loop;
  perform private.log_audit('standings.draw_lot', 'tournament', p_tournament_id, p_tournament_id,
                            null, jsonb_build_object('order', p_team_ids), p_reason);
  perform private.recalculate_standings(p_tournament_id);
  perform private.end_trusted();
  return query select * from public.standings where tournament_id = p_tournament_id order by group_name nulls first, position;
end $$;

-- ---------------------------------------------------------------------
-- DRAWS
-- ---------------------------------------------------------------------
create or replace function public.perform_draw(
  p_tournament_id uuid, p_team_ids uuid[] default null, p_options jsonb default '{}'::jsonb)
returns public.draws language plpgsql security definer set search_path = '' as $$
declare
  v_t public.tournaments;
  v_type text;
  v_teams uuid[];
  v_n int;
  v_order uuid[];
  v_direct uuid[];
  v_rest uuid[];
  v_data jsonb;
  v_size int;
  v_pos int[];
  v_groups int;
  v_seeded uuid[];
  v_group_of jsonb := '{}';
  v_seq jsonb := '[]';
  v_pairs jsonb := '[]';
  v_entries jsonb := '[]';
  i int; k int;
  v_letter text;
  v_draw public.draws;
begin
  perform private.require(private.is_admin(), 'Only administrators can perform a draw');
  select * into v_t from public.tournaments where id = p_tournament_id for update;
  if not found then raise exception 'Tournament not found'; end if;
  if v_t.status not in ('draft', 'registration', 'ready') then
    raise exception 'Draws are only allowed before the tournament starts (status: %)', v_t.status;
  end if;

  v_type := case v_t.format when 'knockout' then 'knockout' when 'league' then 'league' else 'groups' end;
  if exists (select 1 from public.draws where tournament_id = p_tournament_id and draw_type = v_type and status <> 'cancelled') then
    raise exception 'There is already an active % draw. Cancel it (with a reason) before drawing again.', v_type;
  end if;
  if exists (select 1 from public.matches where tournament_id = p_tournament_id
             and (v_type <> 'groups' or stage = 'group')) then
    raise exception 'Matches already exist for this stage. Remove them before drawing.';
  end if;

  if p_team_ids is null then
    select array_agg(id) into v_teams from public.teams
    where tournament_id = p_tournament_id and status in ('registered', 'confirmed');
  else
    select array_agg(distinct x) into v_teams from unnest(p_team_ids) x;
    if array_length(v_teams, 1) <> array_length(p_team_ids, 1) then raise exception 'Duplicate teams in the draw'; end if;
    if exists (select 1 from unnest(v_teams) x where not exists (
                 select 1 from public.teams t where t.id = x and t.tournament_id = p_tournament_id
                 and t.status in ('registered', 'confirmed'))) then
      raise exception 'Every team must belong to this tournament and be registered/confirmed';
    end if;
  end if;
  v_n := coalesce(array_length(v_teams, 1), 0);
  if v_n < 2 then raise exception 'At least 2 teams are required'; end if;
  if v_n > v_t.max_teams then raise exception 'Too many teams (% > max %)', v_n, v_t.max_teams; end if;

  if v_type = 'knockout' then
    -- Optional direct entries (byes) go to the top of the seed list, drawn among themselves.
    select coalesce(array_agg(x::uuid), '{}') into v_direct
      from jsonb_array_elements_text(coalesce(p_options -> 'bye_team_ids', '[]')) x
      where x::uuid = any (v_teams);
    select coalesce(array_agg(x), '{}') into v_rest from unnest(v_teams) x where not (x = any (v_direct));
    v_order := private.shuffle_uuids(v_direct) || private.shuffle_uuids(v_rest);
    v_size := 1; while v_size < v_n loop v_size := v_size * 2; end loop;
    v_pos := private.seed_positions(v_size);
    for i in 1..v_n loop
      v_seq := v_seq || jsonb_build_object('step', i, 'team_id', v_order[i], 'seed', i,
                                           'team_name', (select name from public.teams where id = v_order[i]));
    end loop;
    for k in 1..(v_size / 2) loop
      if v_pos[2 * k - 1] <= v_n and v_pos[2 * k] <= v_n then
        v_pairs := v_pairs || jsonb_build_object('slot', k, 'home_team_id', v_order[v_pos[2 * k - 1]],
                                                 'away_team_id', v_order[v_pos[2 * k]]);
      else
        v_entries := v_entries || to_jsonb(v_order[least(v_pos[2 * k - 1], v_pos[2 * k])]);
      end if;
    end loop;
    v_data := jsonb_build_object('format', v_t.format, 'team_count', v_n, 'bracket_size', v_size,
                                 'byes', v_size - v_n, 'seed_order', to_jsonb(v_order), 'sequence', v_seq,
                                 'first_round', v_pairs, 'direct_entries', v_entries, 'options', p_options);

  elsif v_type = 'groups' then
    v_groups := coalesce((p_options ->> 'group_count')::int, private.setting_int(v_t.settings, '{groups,count}', 2));
    if v_groups < 1 or v_groups > v_n / 2 then raise exception 'Invalid number of groups: %', v_groups; end if;
    -- Seeded teams (heads of group) are spread first, one per group.
    select coalesce(array_agg(x), '{}') into v_seeded
      from (select (jsonb_array_elements_text(coalesce(p_options -> 'seeded_team_ids', '[]')))::uuid x) s
      where x = any (v_teams);
    if array_length(v_seeded, 1) > v_groups then raise exception 'More seeded teams than groups'; end if;
    select coalesce(array_agg(x), '{}') into v_rest from unnest(v_teams) x where not (x = any (v_seeded));
    v_order := private.shuffle_uuids(v_seeded) || private.shuffle_uuids(v_rest);
    for i in 1..v_n loop
      v_letter := chr(65 + ((i - 1) % v_groups));
      v_group_of := v_group_of || jsonb_build_object(v_order[i]::text, v_letter);
      v_seq := v_seq || jsonb_build_object('step', i, 'team_id', v_order[i], 'group', v_letter,
                                           'team_name', (select name from public.teams where id = v_order[i]));
    end loop;
    v_data := jsonb_build_object('format', v_t.format, 'team_count', v_n, 'group_count', v_groups,
                                 'groups', (select jsonb_object_agg(g, ids) from (
                                              select value as g, jsonb_agg(key::uuid order by key) as ids
                                              from jsonb_each_text(v_group_of) group by value) z),
                                 'sequence', v_seq, 'options', p_options);
  else
    v_order := private.shuffle_uuids(v_teams);
    for i in 1..v_n loop
      v_seq := v_seq || jsonb_build_object('step', i, 'team_id', v_order[i], 'position', i,
                                           'team_name', (select name from public.teams where id = v_order[i]));
    end loop;
    v_data := jsonb_build_object('format', v_t.format, 'team_count', v_n, 'fixture_order', to_jsonb(v_order),
                                 'sequence', v_seq, 'options', p_options);
  end if;

  insert into public.draws (tournament_id, draw_type, draw_data, status, performed_by, performed_at)
  values (p_tournament_id, v_type, v_data, 'pending', auth.uid(), now())
  returning * into v_draw;
  perform private.log_audit('draw.performed', 'draw', v_draw.id, p_tournament_id, null, to_jsonb(v_draw));
  return v_draw;
end $$;

create or replace function public.confirm_draw(p_draw_id uuid)
returns public.draws language plpgsql security definer set search_path = '' as $$
declare
  v_draw public.draws;
  v_t public.tournaments;
  v_ids uuid[];
  v_group record;
  v_created int := 0;
begin
  perform private.require(private.is_admin(), 'Only administrators can confirm a draw');
  select * into v_draw from public.draws where id = p_draw_id for update;
  if not found then raise exception 'Draw not found'; end if;
  if v_draw.status <> 'pending' then raise exception 'Only pending draws can be confirmed (status: %)', v_draw.status; end if;
  select * into v_t from public.tournaments where id = v_draw.tournament_id for update;
  perform private.begin_trusted('draw confirmed');

  if v_draw.draw_type = 'knockout' then
    select array_agg(x::uuid order by o) into v_ids
      from jsonb_array_elements_text(v_draw.draw_data -> 'seed_order') with ordinality as j(x, o);
    update public.teams t set seed = s.o from unnest(v_ids) with ordinality s(id, o) where t.id = s.id;
    v_created := private.build_knockout(v_t.id, v_ids, v_draw.id,
                   coalesce((v_t.settings #>> '{knockout,third_place_match}')::boolean, false));
  elsif v_draw.draw_type = 'groups' then
    for v_group in select key as g, value as ids from jsonb_each(v_draw.draw_data -> 'groups') order by key loop
      select array_agg(x::uuid) into v_ids from jsonb_array_elements_text(v_group.ids) x;
      update public.teams set group_name = v_group.g where id = any (v_ids);
      v_created := v_created + private.build_round_robin(v_t.id, v_ids, 'group', v_group.g, v_draw.id,
                     coalesce((v_t.settings #>> '{groups,double_round}')::boolean, false), 1);
    end loop;
    perform private.number_and_label_matches(v_t.id);
  else
    select array_agg(x::uuid order by o) into v_ids
      from jsonb_array_elements_text(v_draw.draw_data -> 'fixture_order') with ordinality as j(x, o);
    v_created := private.build_round_robin(v_t.id, v_ids, 'league', null, v_draw.id,
                   coalesce((v_t.settings #>> '{league,double_round}')::boolean, false), 1);
    perform private.number_and_label_matches(v_t.id);
  end if;

  update public.draws set status = 'confirmed', confirmed_by = auth.uid(), confirmed_at = now()
   where id = p_draw_id returning * into v_draw;
  if v_t.status in ('draft', 'registration') then
    update public.tournaments set status = 'ready' where id = v_t.id;
  end if;
  perform private.recalculate_standings(v_t.id);
  perform private.log_audit('draw.confirmed', 'draw', v_draw.id, v_t.id, null,
                            jsonb_build_object('matches_created', v_created));
  perform private.end_trusted();
  return v_draw;
end $$;

create or replace function public.publish_draw(p_draw_id uuid)
returns public.draws language plpgsql security definer set search_path = '' as $$
declare v_draw public.draws;
begin
  perform private.require(private.is_admin(), 'Only administrators can publish a draw');
  update public.draws set status = 'published', published_at = now()
   where id = p_draw_id and status = 'confirmed' returning * into v_draw;
  if not found then raise exception 'Only confirmed draws can be published'; end if;
  perform private.log_audit('draw.published', 'draw', v_draw.id, v_draw.tournament_id);
  return v_draw;
end $$;

-- Cancel: pending draws freely (with reason); confirmed/published draws only
-- while none of their matches has started — generated matches are removed.
create or replace function public.cancel_draw(p_draw_id uuid, p_reason text)
returns public.draws language plpgsql security definer set search_path = '' as $$
declare
  v_draw public.draws;
  v_old jsonb;
  v_removed int := 0;
begin
  perform private.require(private.is_admin(), 'Only administrators can cancel a draw');
  perform private.require(length(trim(coalesce(p_reason, ''))) >= 5, 'A cancellation reason (min. 5 characters) is required');
  select * into v_draw from public.draws where id = p_draw_id for update;
  if not found then raise exception 'Draw not found'; end if;
  if v_draw.status = 'cancelled' then raise exception 'Draw already cancelled'; end if;
  v_old := to_jsonb(v_draw);
  perform private.begin_trusted(p_reason);

  if v_draw.status in ('confirmed', 'published') then
    if exists (select 1 from public.matches where draw_id = p_draw_id and status in ('live', 'paused', 'completed')) then
      raise exception 'This draw already has matches in progress or finalized; it can no longer be cancelled';
    end if;
    delete from public.matches where draw_id = p_draw_id;
    get diagnostics v_removed = row_count;
    delete from public.tournament_rounds r where r.tournament_id = v_draw.tournament_id
      and not exists (select 1 from public.matches m where m.round_id = r.id);
    if v_draw.draw_type = 'groups' then
      update public.teams set group_name = null where tournament_id = v_draw.tournament_id;
    end if;
    if v_draw.draw_type = 'knockout' then
      update public.teams set seed = null where tournament_id = v_draw.tournament_id;
    end if;
    perform private.recalculate_standings(v_draw.tournament_id);
  end if;

  update public.draws set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(),
                          cancellation_reason = trim(p_reason)
   where id = p_draw_id returning * into v_draw;
  perform private.log_audit('draw.cancelled', 'draw', v_draw.id, v_draw.tournament_id, v_old,
                            to_jsonb(v_draw) || jsonb_build_object('matches_removed', v_removed), p_reason);
  perform private.end_trusted();
  return v_draw;
end $$;

-- ---------------------------------------------------------------------
-- GROUPS -> KNOCKOUT
-- Qualifiers are seeded: all group winners first, then runners-up, etc.,
-- so that A1 meets the lowest-ranked qualifier of another group.
-- ---------------------------------------------------------------------
create or replace function public.generate_knockout_from_groups(
  p_tournament_id uuid, p_qualifiers_per_group int default null, p_force boolean default false)
returns setof public.matches language plpgsql security definer set search_path = '' as $$
declare
  v_t public.tournaments;
  v_q int;
  v_ids uuid[];
  v_labels text[];
begin
  perform private.require(private.is_admin(), 'Only administrators can generate the knockout stage');
  select * into v_t from public.tournaments where id = p_tournament_id for update;
  if v_t.format <> 'groups_knockout' then raise exception 'Tournament format is not groups + knockout'; end if;
  if exists (select 1 from public.matches where tournament_id = p_tournament_id and stage = 'knockout') then
    raise exception 'The knockout stage already exists';
  end if;
  if not p_force and exists (select 1 from public.matches where tournament_id = p_tournament_id
                             and stage = 'group' and status not in ('completed', 'cancelled')) then
    raise exception 'All group matches must be completed first';
  end if;
  v_q := coalesce(p_qualifiers_per_group, private.setting_int(v_t.settings, '{groups,qualifiers_per_group}', 2));
  perform private.begin_trusted('knockout generated from groups');
  perform private.recalculate_standings(p_tournament_id);

  select array_agg(s.team_id order by s.position, s.group_name),
         array_agg(s.position || 'º Grupo ' || s.group_name order by s.position, s.group_name)
    into v_ids, v_labels
  from public.standings s
  where s.tournament_id = p_tournament_id and s.group_name is not null and s.position <= v_q;
  if coalesce(array_length(v_ids, 1), 0) < 2 then raise exception 'Not enough qualified teams'; end if;

  perform private.build_knockout(p_tournament_id, v_ids, null,
            coalesce((v_t.settings #>> '{knockout,third_place_match}')::boolean, false), v_labels);
  perform private.log_audit('knockout.generated', 'tournament', p_tournament_id, p_tournament_id, null,
                            jsonb_build_object('qualified', v_ids));
  perform private.end_trusted();
  return query select * from public.matches where tournament_id = p_tournament_id and stage = 'knockout'
               order by match_number;
end $$;

-- ---------------------------------------------------------------------
-- AUTOMATIC CALENDAR
-- Options override tournament settings: match_duration_minutes,
-- half_time_minutes, break_between_matches_minutes, min_rest_minutes,
-- courts, court_names, daily_start_time, daily_end_time, timezone.
-- ---------------------------------------------------------------------
create or replace function public.generate_schedule(
  p_tournament_id uuid, p_start_at timestamptz, p_options jsonb default '{}'::jsonb,
  p_only_unscheduled boolean default true)
returns setof public.matches language plpgsql security definer set search_path = '' as $$
declare
  v_t public.tournaments;
  v_s jsonb;
  v_slot interval;
  v_gap interval;
  v_rest interval;
  v_courts int;
  v_names jsonb;
  v_tz text;
  v_day_start time;
  v_day_end time;
  v_court_free timestamptz[];
  v_team_end jsonb := '{}';
  v_match_end jsonb := '{}';
  m record;
  f record;
  v_earliest timestamptz;
  v_best timestamptz;
  v_best_court int;
  v_cand timestamptz;
  v_local timestamp;
  c int;
  v_count int := 0;
  v_guard int;
begin
  perform private.require(private.is_admin(), 'Only administrators can generate the calendar');
  select * into v_t from public.tournaments where id = p_tournament_id for update;
  if not found then raise exception 'Tournament not found'; end if;
  v_s := v_t.settings || coalesce(p_options, '{}');
  v_slot := make_interval(mins => private.setting_int(v_s, '{match_duration_minutes}', 20)
                               + private.setting_int(v_s, '{half_time_minutes}', 0));
  v_gap := make_interval(mins => private.setting_int(v_s, '{break_between_matches_minutes}', 0));
  v_rest := make_interval(mins => private.setting_int(v_s, '{min_rest_minutes}', 0));
  v_courts := greatest(private.setting_int(v_s, '{courts}', 1), 1);
  v_names := coalesce(v_s -> 'court_names', '[]');
  v_tz := coalesce(v_s ->> 'timezone', 'UTC');
  v_day_start := coalesce(v_s ->> 'daily_start_time', '00:00')::time;
  v_day_end := coalesce(v_s ->> 'daily_end_time', '23:59')::time;
  if v_day_end - v_day_start < v_slot then raise exception 'Daily window is shorter than one match'; end if;
  v_court_free := array_fill(p_start_at, array[v_courts]);

  perform private.begin_trusted('calendar generated');
  for m in
    select mt.* from public.matches mt left join public.tournament_rounds r on r.id = mt.round_id
    where mt.tournament_id = p_tournament_id and mt.status in ('scheduled', 'postponed')
      and (not p_only_unscheduled or mt.scheduled_at is null)
    order by r.round_order nulls last, mt.match_number
  loop
    v_earliest := p_start_at;
    if m.home_team_id is not null and v_team_end ? m.home_team_id::text then
      v_earliest := greatest(v_earliest, (v_team_end ->> m.home_team_id::text)::timestamptz + v_rest);
    end if;
    if m.away_team_id is not null and v_team_end ? m.away_team_id::text then
      v_earliest := greatest(v_earliest, (v_team_end ->> m.away_team_id::text)::timestamptz + v_rest);
    end if;
    -- a knockout slot waits for the matches that feed it
    for f in select id, scheduled_at, home_team_id, away_team_id from public.matches
             where next_match_id = m.id or loser_next_match_id = m.id loop
      v_earliest := greatest(v_earliest,
        coalesce((v_match_end ->> f.id::text)::timestamptz, f.scheduled_at + v_slot, p_start_at) + v_rest);
    end loop;

    v_best := null;
    for c in 1..v_courts loop
      v_cand := greatest(v_court_free[c], v_earliest);
      -- respect the daily window
      v_guard := 0;
      loop
        v_local := v_cand at time zone v_tz;
        if v_local::time < v_day_start then
          v_cand := (v_local::date + v_day_start) at time zone v_tz;
        elsif (v_local + v_slot)::time > v_day_end or (v_local + v_slot)::date > v_local::date then
          v_cand := ((v_local::date + 1) + v_day_start) at time zone v_tz;
        else
          exit;
        end if;
        v_guard := v_guard + 1;
        exit when v_guard > 3;
      end loop;
      if v_best is null or v_cand < v_best then
        v_best := v_cand; v_best_court := c;
      end if;
    end loop;

    update public.matches set scheduled_at = v_best,
      venue = coalesce(v_names ->> (v_best_court - 1), 'Quadra ' || v_best_court),
      status = 'scheduled'
    where id = m.id;
    v_court_free[v_best_court] := v_best + v_slot + v_gap;
    v_match_end := v_match_end || jsonb_build_object(m.id::text, v_best + v_slot);
    if m.home_team_id is not null then v_team_end := v_team_end || jsonb_build_object(m.home_team_id::text, v_best + v_slot); end if;
    if m.away_team_id is not null then v_team_end := v_team_end || jsonb_build_object(m.away_team_id::text, v_best + v_slot); end if;
    v_count := v_count + 1;
  end loop;

  perform private.log_audit('calendar.generated', 'tournament', p_tournament_id, p_tournament_id, null,
                            jsonb_build_object('matches_scheduled', v_count, 'start_at', p_start_at, 'options', p_options));
  perform private.end_trusted();
  return query select * from public.matches where tournament_id = p_tournament_id order by scheduled_at nulls last, match_number;
end $$;

-- Manual reschedule with mandatory reason + optional automatic announcement.
create or replace function public.reschedule_match(
  p_match_id uuid, p_scheduled_at timestamptz, p_venue text default null, p_reason text default null,
  p_announce boolean default true)
returns public.matches language plpgsql security definer set search_path = '' as $$
declare v_m public.matches; v_old timestamptz; v_tz text;
begin
  perform private.require(private.is_admin(), 'Only administrators can reschedule matches');
  select * into v_m from public.matches where id = p_match_id for update;
  if not found then raise exception 'Match not found'; end if;
  if v_m.status in ('completed', 'live', 'paused') then raise exception 'Match already started or finalized'; end if;
  v_old := v_m.scheduled_at;
  select coalesce(settings ->> 'timezone', 'UTC') into v_tz from public.tournaments where id = v_m.tournament_id;
  perform private.begin_trusted(coalesce(p_reason, 'rescheduled'));
  update public.matches set scheduled_at = p_scheduled_at, venue = coalesce(p_venue, venue),
         status = case when status = 'postponed' then 'scheduled' else status end
   where id = p_match_id returning * into v_m;
  if p_announce and v_old is not null then
    insert into public.announcements (tournament_id, title, content, category, audience, match_id, published, created_by)
    values (v_m.tournament_id, 'Alteração de horário — Jogo ' || v_m.match_number,
            'O jogo ' || v_m.match_number || ' foi reagendado para '
              || to_char(p_scheduled_at at time zone v_tz, 'DD/MM/YYYY HH24:MI')
              || coalesce(' (' || v_m.venue || ')', '') || coalesce('. Motivo: ' || p_reason, '.'),
            'schedule_change', 'public', v_m.id, true, auth.uid());
  end if;
  perform private.end_trusted();
  return v_m;
end $$;

-- Lock down: internal building blocks are never callable from the API.
revoke execute on all functions in schema private from public, anon, authenticated;
grant execute on function
  private.current_role_name(), private.is_admin(), private.is_staff(), private.has_permission(text),
  private.is_team_captain(uuid), private.is_team_player(uuid), private.is_team_member(uuid),
  private.is_tournament_captain(uuid), private.is_tournament_participant(uuid),
  private.is_tournament_public(uuid), private.can_view_tournament(uuid), private.my_player_id(),
  private.is_captain_of_player(uuid), private.can_view_player(uuid), private.try_uuid(text),
  private.is_trusted(), private.is_backend_context()
to anon, authenticated;
