-- Edition 1 (kotc-edition-1): records the manual draw from the official
-- schedule poster, the group-stage order and the official times.
-- One atomic block: if any check fails nothing is saved.
do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-edition-1');
  v_admin uuid := (select id from public.profiles where role = 'admin' order by created_at limit 1);
  -- poster: group positions (A1..D3)
  v_pos jsonb := '{
    "A1": "vasco de boston", "A2": "galáticos fc", "A3": "galo doido mv",
    "B1": "barca fc", "B2": "classe a", "B3": "waltham fc",
    "C1": "guayas fc", "C2": "trem bala f.c", "C3": "favela fc",
    "D1": "xv fut7 kings", "D2": "marquense de lawrence", "D3": "vip barber fc"}';
  -- poster: game order (home x away)
  v_games text[][] := array[
    ['A1','A2'], ['B1','B2'], ['C1','C2'], ['D1','D2'],
    ['A2','A3'], ['B2','B3'], ['C2','C3'], ['D2','D3'],
    ['A1','A3'], ['B1','B3'], ['C1','C3'], ['D1','D3']];
  v_id jsonb := '{}';     -- code -> team id
  v_manual jsonb := '{}'; -- team id -> group letter
  v_d public.draws;
  r record;
  v_m uuid;
  i int;
  v_home uuid; v_away uuid;
  v_expected timestamptz;
begin
  if v_t is null then raise exception 'Edition 1 not found'; end if;
  if v_admin is null then raise exception 'No administrator profile'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', v_admin::text, true);

  if exists (select 1 from public.draws where tournament_id = v_t and status <> 'cancelled') then
    raise exception 'Edition 1 already has an active draw; cancel it first';
  end if;
  if exists (select 1 from public.matches where tournament_id = v_t) then
    raise exception 'Edition 1 already has matches; reset first';
  end if;

  -- 1) official format settings
  perform private.begin_trusted('edition 1 official schedule');
  update public.tournaments set settings = settings || jsonb_build_object(
      'groups', jsonb_build_object('count', 4, 'qualifiers_per_group', 2, 'double_round', false),
      'knockout', coalesce(settings -> 'knockout', '{}') || jsonb_build_object(
          'third_place_match', false,
          'pairings', '[{"code": "QF1", "home": "1A", "away": "2B"}, {"code": "QF2", "home": "1B", "away": "2A"},
                        {"code": "QF3", "home": "1C", "away": "2D"}, {"code": "QF4", "home": "1D", "away": "2C"}]'::jsonb,
          'next_round', '[["QF1", "QF3"], ["QF2", "QF4"]]'::jsonb),
      'stage_timing', '{"group": {"slot_minutes": 23, "gap_minutes": 7},
                        "quarterfinal": {"slot_minutes": 33, "gap_minutes": 7, "gap_before_minutes": 27},
                        "semifinal": {"slot_minutes": 33, "gap_minutes": 7, "gap_before_minutes": 17},
                        "final": {"slot_minutes": 33, "gap_minutes": 7, "gap_before_minutes": 17}}'::jsonb,
      'tiebreakers', '["points", "wins", "goal_difference", "goals_for", "red_cards", "yellow_cards", "draw_lot"]'::jsonb,
      'match_duration_minutes', 20, 'halves', 2, 'half_time_minutes', 3,
      'break_between_matches_minutes', 7, 'min_rest_minutes', 10,
      'daily_start_time', '09:00', 'daily_end_time', '22:00', 'courts', 1)
  where id = v_t;
  perform private.end_trusted();

  -- 2) teams from the poster (exact names, case-insensitive)
  for r in select key as code, value as nm from jsonb_each_text(v_pos) loop
    if (select count(*) from public.teams where tournament_id = v_t and lower(name) = r.nm) <> 1 then
      raise exception 'Team % (%) not found exactly once', r.nm, r.code;
    end if;
    v_id := v_id || jsonb_build_object(r.code, (select id from public.teams where tournament_id = v_t and lower(name) = r.nm));
    v_manual := v_manual || jsonb_build_object(v_id ->> r.code, left(r.code, 1));
  end loop;

  -- 3) manual draw -> confirm (creates the 12 group matches)
  v_d := public.perform_draw(v_t, null, jsonb_build_object('group_count', 4, 'manual_groups', v_manual));
  v_d := public.confirm_draw(v_d.id);
  if (select count(*) from public.matches where tournament_id = v_t and stage = 'group') <> 12 then
    raise exception 'Expected 12 group matches';
  end if;

  -- 4) poster order and home/away
  perform private.begin_trusted('edition 1 official game order');
  update public.matches set match_number = match_number + 1000 where tournament_id = v_t;
  for i in 1..12 loop
    v_home := (v_id ->> v_games[i][1])::uuid; v_away := (v_id ->> v_games[i][2])::uuid;
    select id into v_m from public.matches where tournament_id = v_t and stage = 'group'
      and ((home_team_id = v_home and away_team_id = v_away) or (home_team_id = v_away and away_team_id = v_home));
    if v_m is null then raise exception 'Game % not found', i; end if;
    update public.matches set match_number = i, home_team_id = v_home, away_team_id = v_away, scheduled_at = null where id = v_m;
  end loop;
  if exists (select 1 from public.matches where tournament_id = v_t and match_number > 1000) then
    raise exception 'Unexpected extra matches';
  end if;
  perform private.end_trusted();

  -- 5) official times: game 1 at 9:10 AM, then every 30 minutes
  perform public.generate_schedule(v_t, '2026-12-20 09:10:00 America/New_York'::timestamptz);
  for i in 1..12 loop
    v_expected := '2026-12-20 09:10:00 America/New_York'::timestamptz + make_interval(mins => 30 * (i - 1));
    if (select scheduled_at from public.matches where tournament_id = v_t and match_number = i) is distinct from v_expected then
      raise exception 'Game % time mismatch', i;
    end if;
  end loop;

  -- 6) publish: groups and games become visible to everyone
  v_d := public.publish_draw(v_d.id);
end $$;
select 'EDITION1_APPLIED' as result;
