-- =====================================================================
-- KINGS OF THE COURT — 0800 EVENT FORMATS
-- * Custom knockout pairings after groups (e.g. 1A x 2B, 1B x 2A ...),
--   with play order and which winners meet next (SF1 = QF1 x QF3).
-- * Per-stage timing for the automatic calendar (slot length, gap between
--   matches of the same stage and gap before a stage starts).
-- * Group-stage matches numbered group by group (A, B, C, D).
--
-- settings.knockout.pairings   = [{"code":"QF1","home":"1A","away":"2B"}, ...]   (play order)
-- settings.knockout.next_round = [["QF1","QF3"],["QF2","QF4"]]                    (who meets next)
-- settings.stage_timing        = {"group": {"slot_minutes":20,"gap_minutes":10},
--                                 "quarterfinal": {"slot_minutes":20,"gap_minutes":10,"gap_before_minutes":20}, ...}
-- =====================================================================

-- Group stage first, group by group; knockout afterwards by round.
create or replace function private.number_and_label_matches(p_tournament uuid)
returns void language plpgsql as $$
begin
  with base as (select coalesce(max(match_number), 0) as n from public.matches where tournament_id = p_tournament),
  ordered as (
    select m.id, row_number() over (order by
             case when m.stage = 'group' then 0 else 1 end,
             case when m.stage = 'group' then m.group_name end nulls first,
             r.round_order nulls last, m.group_name nulls first,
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
-- GROUPS -> KNOCKOUT with optional custom pairings
-- ---------------------------------------------------------------------
create or replace function public.generate_knockout_from_groups(
  p_tournament_id uuid, p_qualifiers_per_group int default null, p_force boolean default false)
returns setof public.matches language plpgsql security definer set search_path = '' as $$
declare
  v_t public.tournaments;
  v_q int;
  v_ids uuid[];
  v_labels text[];
  v_pairs jsonb;
  v_next jsonb;
  v_order text[];          -- pair codes in bracket order (adjacent pairs meet next)
  v_n int;
  v_size int;
  v_pos int[];
  v_seed_ids uuid[];
  v_seed_labels text[];
  v_pair jsonb;
  v_code text;
  k int;
  v_first_round int;
  v_base int;
  v_used text[] := '{}';
  v_tid uuid;
  v_lbl text;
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

  v_pairs := v_t.settings #> '{knockout,pairings}';

  if v_pairs is null or jsonb_typeof(v_pairs) <> 'array' or jsonb_array_length(v_pairs) = 0 then
    -- default: all group winners first, then runners-up (standard seeding)
    select array_agg(s.team_id order by s.position, s.group_name),
           array_agg(s.position || 'º Grupo ' || s.group_name order by s.position, s.group_name)
      into v_ids, v_labels
    from public.standings s
    where s.tournament_id = p_tournament_id and s.group_name is not null and s.position <= v_q;
    if coalesce(array_length(v_ids, 1), 0) < 2 then raise exception 'Not enough qualified teams'; end if;
    perform private.build_knockout(p_tournament_id, v_ids, null,
              coalesce((v_t.settings #>> '{knockout,third_place_match}')::boolean, false), v_labels);
  else
    v_n := jsonb_array_length(v_pairs);
    v_size := v_n * 2;
    if v_size & (v_size - 1) <> 0 then raise exception 'The number of first-round pairings must be a power of two (2, 4, 8...)'; end if;

    -- bracket order: flatten next_round (["QF1","QF3"],["QF2","QF4"]) or keep play order
    v_next := v_t.settings #> '{knockout,next_round}';
    if v_next is not null and jsonb_typeof(v_next) = 'array' and jsonb_array_length(v_next) > 0 then
      select array_agg(x order by o1, o2) into v_order
      from jsonb_array_elements(v_next) with ordinality a(grp, o1),
           jsonb_array_elements_text(a.grp) with ordinality b(x, o2);
      if coalesce(array_length(v_order, 1), 0) <> v_n then
        raise exception 'next_round must list every first-round pairing exactly once';
      end if;
    else
      select array_agg(p ->> 'code' order by o) into v_order from jsonb_array_elements(v_pairs) with ordinality t(p, o);
    end if;

    v_pos := private.seed_positions(v_size);
    v_seed_ids := array_fill(null::uuid, array[v_size]);
    v_seed_labels := array_fill(null::text, array[v_size]);
    for k in 1..v_n loop
      select p into v_pair from jsonb_array_elements(v_pairs) p where p ->> 'code' = v_order[k];
      if v_pair is null then raise exception 'Unknown pairing code %', v_order[k]; end if;
      foreach v_code in array array[v_pair ->> 'home', v_pair ->> 'away'] loop
        if v_code = any (v_used) then raise exception 'Position % is used twice in the pairings', v_code; end if;
        v_used := v_used || v_code;
      end loop;
      -- home -> seed position pos[2k-1], away -> pos[2k]
      select s.team_id, s.position || 'º Grupo ' || s.group_name into v_tid, v_lbl
        from public.standings s where s.tournament_id = p_tournament_id
         and s.group_name = upper(substr(v_pair ->> 'home', 2)) and s.position = substr(v_pair ->> 'home', 1, 1)::int;
      v_seed_ids[v_pos[2 * k - 1]] := v_tid; v_seed_labels[v_pos[2 * k - 1]] := v_lbl; v_tid := null; v_lbl := null;
      select s.team_id, s.position || 'º Grupo ' || s.group_name into v_tid, v_lbl
        from public.standings s where s.tournament_id = p_tournament_id
         and s.group_name = upper(substr(v_pair ->> 'away', 2)) and s.position = substr(v_pair ->> 'away', 1, 1)::int;
      v_seed_ids[v_pos[2 * k]] := v_tid; v_seed_labels[v_pos[2 * k]] := v_lbl; v_tid := null; v_lbl := null;
      if v_seed_ids[v_pos[2 * k - 1]] is null or v_seed_ids[v_pos[2 * k]] is null then
        raise exception 'Pairing % refers to a position that does not exist (%, %)', v_order[k], v_pair ->> 'home', v_pair ->> 'away';
      end if;
    end loop;

    perform private.build_knockout(p_tournament_id, v_seed_ids, null,
              coalesce((v_t.settings #>> '{knockout,third_place_match}')::boolean, false), v_seed_labels);

    -- renumber first-round matches by PLAY order (QF1, QF2, QF3, QF4)
    select min(r2.round_order) into v_first_round from public.tournament_rounds r2
      join public.matches m on m.round_id = r2.id where m.tournament_id = p_tournament_id and m.stage = 'knockout';
    select min(m.match_number) into v_base from public.matches m join public.tournament_rounds r2 on r2.id = m.round_id
      where m.tournament_id = p_tournament_id and r2.round_order = v_first_round;
    update public.matches m set match_number = m.match_number + 100000
      from public.tournament_rounds r2
     where r2.id = m.round_id and m.tournament_id = p_tournament_id and r2.round_order = v_first_round;
    update public.matches m set match_number = v_base - 1 + (
             select o from jsonb_array_elements(v_pairs) with ordinality t(p, o) where p ->> 'code' = v_order[m.bracket_position])
      from public.tournament_rounds r2
     where r2.id = m.round_id and m.tournament_id = p_tournament_id and r2.round_order = v_first_round;
    -- refresh the "Vencedor Jogo N" labels of the next rounds
    perform private.number_and_label_matches(p_tournament_id);
  end if;

  perform private.log_audit('knockout.generated', 'tournament', p_tournament_id, p_tournament_id, null,
                            jsonb_build_object('pairings', v_pairs));
  perform private.end_trusted();
  return query select * from public.matches where tournament_id = p_tournament_id and stage = 'knockout'
               order by match_number;
end $$;

-- ---------------------------------------------------------------------
-- AUTOMATIC CALENDAR with per-stage timing
-- Matches are scheduled in match-number order. For each match:
--   slot  = stage_timing[stage].slot_minutes   (default: duration + half time)
--   gap   = stage_timing[stage].gap_minutes    (default: break_between_matches_minutes)
--   when the stage changes on a court: stage_timing[stage].gap_before_minutes (default: gap)
-- Teams always rest min_rest_minutes; knockout slots wait for their feeders.
-- ---------------------------------------------------------------------
create or replace function public.generate_schedule(
  p_tournament_id uuid, p_start_at timestamptz, p_options jsonb default '{}'::jsonb,
  p_only_unscheduled boolean default true)
returns setof public.matches language plpgsql security definer set search_path = '' as $$
declare
  v_t public.tournaments;
  v_s jsonb;
  v_def_slot int;
  v_def_gap int;
  v_rest interval;
  v_courts int;
  v_names jsonb;
  v_tz text;
  v_day_start time;
  v_day_end time;
  v_court_end timestamptz[];
  v_court_stage text[];
  v_team_end jsonb := '{}';
  v_match_end jsonb := '{}';
  m record;
  f record;
  v_stage text;
  v_timing jsonb;
  v_slot interval;
  v_gap interval;
  v_gap_before interval;
  v_earliest timestamptz;
  v_best timestamptz;
  v_best_court int;
  v_cand timestamptz;
  v_local timestamp;
  c int;
  v_count int := 0;
  v_guard int;
  v_local_stage text;
begin
  perform private.require(private.is_admin(), 'Only administrators can generate the calendar');
  select * into v_t from public.tournaments where id = p_tournament_id for update;
  if not found then raise exception 'Tournament not found'; end if;
  v_s := v_t.settings || coalesce(p_options, '{}');
  v_def_slot := private.setting_int(v_s, '{match_duration_minutes}', 20) + private.setting_int(v_s, '{half_time_minutes}', 0);
  v_def_gap := private.setting_int(v_s, '{break_between_matches_minutes}', 0);
  v_rest := make_interval(mins => private.setting_int(v_s, '{min_rest_minutes}', 0));
  v_courts := greatest(private.setting_int(v_s, '{courts}', 1), 1);
  v_names := coalesce(v_s -> 'court_names', '[]');
  v_tz := coalesce(v_s ->> 'timezone', 'UTC');
  v_day_start := coalesce(v_s ->> 'daily_start_time', '00:00')::time;
  v_day_end := coalesce(v_s ->> 'daily_end_time', '23:59')::time;
  v_court_end := array_fill(null::timestamptz, array[v_courts]);
  v_court_stage := array_fill(null::text, array[v_courts]);

  -- continue after matches that already have a time (e.g. knockout after the group stage)
  if p_only_unscheduled then
    for c in 1..v_courts loop
      select mt.scheduled_at + make_interval(mins => coalesce((v_s #>> array['stage_timing', coalesce(r.stage_type, mt.stage), 'slot_minutes'])::int, v_def_slot)),
             coalesce(r.stage_type, mt.stage)
        into v_cand, v_local_stage
      from public.matches mt left join public.tournament_rounds r on r.id = mt.round_id
      where mt.tournament_id = p_tournament_id and mt.scheduled_at is not null and mt.status <> 'cancelled'
        and mt.venue = coalesce(v_names ->> (c - 1), 'Quadra ' || c)
      order by mt.scheduled_at desc limit 1;
      v_court_end[c] := v_cand; v_court_stage[c] := v_local_stage; v_cand := null; v_local_stage := null;
    end loop;
    for f in select mt.home_team_id, mt.away_team_id, mt.scheduled_at + make_interval(mins => coalesce(
               (v_s #>> array['stage_timing', coalesce(r.stage_type, mt.stage), 'slot_minutes'])::int, v_def_slot)) as ends
             from public.matches mt left join public.tournament_rounds r on r.id = mt.round_id
             where mt.tournament_id = p_tournament_id and mt.scheduled_at is not null and mt.status <> 'cancelled'
             order by mt.scheduled_at loop
      if f.home_team_id is not null then v_team_end := v_team_end || jsonb_build_object(f.home_team_id::text, f.ends); end if;
      if f.away_team_id is not null then v_team_end := v_team_end || jsonb_build_object(f.away_team_id::text, f.ends); end if;
    end loop;
  end if;

  perform private.begin_trusted('calendar generated');
  for m in
    select mt.*, coalesce(r.stage_type, mt.stage) as stage_key from public.matches mt
    left join public.tournament_rounds r on r.id = mt.round_id
    where mt.tournament_id = p_tournament_id and mt.status in ('scheduled', 'postponed')
      and (not p_only_unscheduled or mt.scheduled_at is null)
    order by mt.match_number nulls last, r.round_order nulls last
  loop
    v_stage := m.stage_key;
    v_timing := coalesce(v_s #> array['stage_timing', v_stage], '{}');
    v_slot := make_interval(mins => coalesce((v_timing ->> 'slot_minutes')::int, v_def_slot));
    v_gap := make_interval(mins => coalesce((v_timing ->> 'gap_minutes')::int, v_def_gap));
    v_gap_before := make_interval(mins => coalesce((v_timing ->> 'gap_before_minutes')::int, (v_timing ->> 'gap_minutes')::int, v_def_gap));

    v_earliest := p_start_at;
    if m.home_team_id is not null and v_team_end ? m.home_team_id::text then
      v_earliest := greatest(v_earliest, (v_team_end ->> m.home_team_id::text)::timestamptz + v_rest);
    end if;
    if m.away_team_id is not null and v_team_end ? m.away_team_id::text then
      v_earliest := greatest(v_earliest, (v_team_end ->> m.away_team_id::text)::timestamptz + v_rest);
    end if;
    for f in select id, scheduled_at from public.matches where next_match_id = m.id or loser_next_match_id = m.id loop
      v_earliest := greatest(v_earliest, coalesce((v_match_end ->> f.id::text)::timestamptz, f.scheduled_at + v_slot, p_start_at) + v_rest);
    end loop;

    v_best := null;
    for c in 1..v_courts loop
      v_cand := case when v_court_end[c] is null then v_earliest
                     else greatest(v_court_end[c] + case when v_court_stage[c] is distinct from v_stage then v_gap_before else v_gap end,
                                   v_earliest) end;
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
      venue = coalesce(v_names ->> (v_best_court - 1), 'Quadra ' || v_best_court), status = 'scheduled'
    where id = m.id;
    v_court_end[v_best_court] := v_best + v_slot;
    v_court_stage[v_best_court] := v_stage;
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

revoke execute on function private.number_and_label_matches(uuid) from public, anon, authenticated;
revoke execute on function public.generate_knockout_from_groups(uuid, int, boolean), public.generate_schedule(uuid, timestamptz, jsonb, boolean) from public, anon;
grant execute on function public.generate_knockout_from_groups(uuid, int, boolean), public.generate_schedule(uuid, timestamptz, jsonb, boolean) to authenticated, service_role;
