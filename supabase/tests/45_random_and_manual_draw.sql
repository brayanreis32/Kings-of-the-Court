-- =====================================================================
-- Group draw: groups are random (not A,B,C,D rotation) and a manual draw
-- (done outside the system) can be recorded and confirmed.
-- =====================================================================
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;

insert into public.tournaments (name, slug, edition, format, max_teams, is_published, settings)
values ('KOTC random draw', 'kotc-random-draw', 94, 'groups_knockout', 12, false,
        '{"groups": {"count": 4, "qualifiers_per_group": 2}}');
insert into public.teams (tournament_id, name, short_name)
select t.id, 'Rand ' || lpad(g::text, 2, '0'), 'R' || g from public.tournaments t, generate_series(1, 12) g where t.slug = 'kotc-random-draw';

do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-random-draw');
  v_d public.draws;
  v_rotation int := 0;
  v_pattern text;
  v_manual jsonb := '{}';
  v_r record;
  i int;
begin
  -- 1) random draws: balanced groups, and the letter order is not always the fixed rotation
  for i in 1..12 loop
    v_d := public.perform_draw(v_t);
    select string_agg(s ->> 'group', '' order by (s ->> 'step')::int) into v_pattern
      from jsonb_array_elements(v_d.draw_data -> 'sequence') s;
    perform tests.assert((select bool_and(c = 3) from (
                            select count(*) c from jsonb_array_elements(v_d.draw_data -> 'sequence') s group by s ->> 'group') z)
                         and (select count(distinct s ->> 'group') from jsonb_array_elements(v_d.draw_data -> 'sequence') s) = 4,
                         'random draw keeps 4 groups of 3 (' || v_pattern || ')');
    if v_pattern = 'ABCDABCDABCD' then v_rotation := v_rotation + 1; end if;
    perform public.cancel_draw(v_d.id, 'test random');
  end loop;
  perform tests.assert(v_rotation < 12, 'group letters are shuffled, not a fixed rotation');

  -- 2) seeded teams still land in distinct groups
  v_d := public.perform_draw(v_t, null, jsonb_build_object('seeded_team_ids',
           (select jsonb_agg(id) from (select id from public.teams where tournament_id = v_t order by name limit 4) z)));
  perform tests.assert((select count(distinct s ->> 'group') from jsonb_array_elements(v_d.draw_data -> 'sequence') s
                        where (s ->> 'team_id')::uuid in (select id from public.teams where tournament_id = v_t order by name limit 4)) = 4,
                       'seeded teams in 4 different groups');
  perform public.cancel_draw(v_d.id, 'test seeded');

  -- 3) manual draw: validation
  for v_r in select id, row_number() over (order by name) n from public.teams where tournament_id = v_t loop
    v_manual := v_manual || jsonb_build_object(v_r.id::text, chr(64 + ((v_r.n - 1) / 3 + 1)::int));
  end loop;
  perform tests.expect_error(format($q$select public.perform_draw(%L, null, %L)$q$, v_t,
            jsonb_build_object('manual_groups', v_manual - (select min(key) from jsonb_each(v_manual)))), 'manual missing team', 'assigned');
  perform tests.expect_error(format($q$select public.perform_draw(%L, null, %L)$q$, v_t,
            jsonb_build_object('manual_groups', v_manual || jsonb_build_object((select min(key) from jsonb_each(v_manual)), 'E'))), 'manual bad letter', 'Invalid manual groups');

  -- 4) manual draw: recorded as given, confirmed into matches
  v_d := public.perform_draw(v_t, null, jsonb_build_object('manual_groups', v_manual));
  perform tests.assert((v_d.draw_data ->> 'manual')::boolean, 'draw flagged manual');
  perform tests.assert(not exists (select 1 from jsonb_array_elements(v_d.draw_data -> 'sequence') s
                                   where v_manual ->> (s ->> 'team_id') <> s ->> 'group'), 'manual groups kept');
  v_d := public.confirm_draw(v_d.id);
  perform tests.assert((select string_agg(name, ',' order by name) from public.teams where tournament_id = v_t and group_name = 'A')
                       = 'Rand 01,Rand 02,Rand 03', 'group A as chosen by the admin');
  perform tests.assert((select count(*) from public.matches where tournament_id = v_t and stage = 'group') = 12, '12 group matches after manual draw');
end $$;
reset role;

-- quick entry of a past result (from postponed), atomic
do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-random-draw');
  v_m public.matches := (select m from public.matches m where tournament_id = v_t and match_number = 1);
  v_r public.matches;
begin
  perform public.set_match_status(v_m.id, 'postponed', 'Aconteceu');
  perform tests.expect_error(format($q$select public.record_match_result(%L, %L, 1, 0)$q$, v_m.id,
            jsonb_build_array(jsonb_build_object('team_id', v_m.home_team_id, 'type', 'goal'),
                              jsonb_build_object('team_id', v_m.home_team_id, 'type', 'goal'))), 'score lower than goals', 'lower');
  perform tests.assert((select status from public.matches where id = v_m.id) = 'postponed', 'failed entry saves nothing');
  v_r := public.record_match_result(v_m.id,
            jsonb_build_array(jsonb_build_object('team_id', v_m.home_team_id, 'type', 'goal', 'minute', 3),
                              jsonb_build_object('team_id', v_m.away_team_id, 'type', 'goal'),
                              jsonb_build_object('team_id', v_m.home_team_id, 'type', 'goal'),
                              jsonb_build_object('team_id', v_m.away_team_id, 'type', 'yellow_card'),
                              jsonb_build_object('team_id', v_m.away_team_id, 'type', 'red_card')), 2, 1);
  perform tests.assert(v_r.status = 'completed' and v_r.home_score = 2 and v_r.away_score = 1, 'past result recorded 2x1');
  perform tests.assert((select count(*) from public.match_events where match_id = v_m.id) = 5, '5 events saved');
  perform tests.assert((select red_cards from public.standings where team_id = v_m.away_team_id) = 1, 'red card in standings');
end $$;
reset role;
