-- =====================================================================
-- League with head-to-head tie-break, groups + knockout, draw cancel.
-- =====================================================================
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;

-- ---------- LEAGUE ----------------------------------------------------
insert into public.tournaments (name, slug, edition, format, max_teams, is_published)
values ('KOTC League Test', 'kotc-league-test', 90, 'league', 4, true);
insert into public.teams (tournament_id, name, short_name)
select id, x.n, x.s from public.tournaments, (values ('Alpha', 'ALP'), ('Zeta', 'ZET'), ('Charlie', 'CHA'), ('Delta', 'DEL')) x(n, s)
where slug = 'kotc-league-test';

do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-league-test');
  v_d public.draws;
begin
  v_d := public.perform_draw(v_t);
  perform tests.assert(v_d.draw_type = 'league', 'league draw type');
  -- cancel without reason is refused; with reason works
  perform tests.expect_error(format($q$select public.cancel_draw(%L, '')$q$, v_d.id), 'cancel without reason', 'reason');
  v_d := public.cancel_draw(v_d.id, 'Team list was incomplete');
  perform tests.assert(v_d.status = 'cancelled' and v_d.cancelled_by = auth.uid(), 'draw cancelled with author');
  perform tests.assert(exists (select 1 from public.audit_logs where action = 'draw.cancelled' and reason = 'Team list was incomplete'),
                       'cancellation audited');

  v_d := public.perform_draw(v_t);
  v_d := public.confirm_draw(v_d.id);
  perform tests.assert((select count(*) from public.matches where tournament_id = v_t) = 6, 'single round robin of 4 = 6 matches');
  perform tests.assert((select count(*) from public.tournament_rounds where tournament_id = v_t) = 3, '3 matchdays');
  perform tests.assert(not exists (
      select 1 from public.matches a join public.matches b on a.id <> b.id and a.tournament_id = b.tournament_id
       and least(a.home_team_id, a.away_team_id) = least(b.home_team_id, b.away_team_id)
       and greatest(a.home_team_id, a.away_team_id) = greatest(b.home_team_id, b.away_team_id)
      where a.tournament_id = v_t), 'no duplicated pairing');
  perform tests.assert(not exists (
      select 1 from public.matches m where m.tournament_id = v_t group by m.round_id, m.home_team_id having count(*) > 1),
      'a team plays once per matchday');

  -- Zeta and Alpha: same points, wins, goal difference and goals for. Zeta won the direct match.
  perform tests.play(v_t, 'Zeta', 'Alpha', 1, 0);
  perform tests.play(v_t, 'Alpha', 'Charlie', 2, 0);
  perform tests.play(v_t, 'Alpha', 'Delta', 1, 0);
  perform tests.play(v_t, 'Zeta', 'Charlie', 0, 1);
  perform tests.play(v_t, 'Zeta', 'Delta', 2, 0);
  perform tests.play(v_t, 'Charlie', 'Delta', 0, 0);

  perform tests.assert((select team_name from public.v_standings where tournament_id = v_t and position = 1) = 'Zeta',
                       'head-to-head puts Zeta first');
  perform tests.assert((select team_name from public.v_standings where tournament_id = v_t and position = 2) = 'Alpha', 'Alpha second');
  perform tests.assert((select points from public.v_standings where tournament_id = v_t and team_name = 'Charlie') = 4, 'Charlie 4 pts');
  perform tests.assert((select form from public.v_standings where tournament_id = v_t and team_name = 'Delta') @> array['D', 'L'], 'form');
  perform tests.assert((select champion_name from public.v_tournament_champions where tournament_id = v_t) = 'Zeta', 'league champion');
  perform tests.assert((select status from public.tournaments where id = v_t) = 'completed', 'league completed');

  -- change tie-breakers: without head-to-head, Alpha/Zeta are fully tied -> draw lot decides
  update public.tournaments set settings = settings || '{"tiebreakers": ["points", "wins", "goal_difference", "goals_for"]}'
   where id = v_t;
  perform public.recalculate_standings(v_t);
  perform tests.assert((select count(*) from public.get_unresolved_ties(v_t)) = 1, 'one unresolved tie detected');
  update public.tournaments set settings = settings || '{"tiebreakers": ["points", "wins", "goal_difference", "goals_for", "draw_lot"]}'
   where id = v_t;
  perform public.set_draw_lot_order(v_t, array[tests.team(v_t, 'Alpha'), tests.team(v_t, 'Zeta')], 'Coin toss at the venue');
  perform tests.assert((select team_name from public.v_standings where tournament_id = v_t and position = 1) = 'Alpha',
                       'draw lot respected');
end $$;

-- ---------- GROUPS + KNOCKOUT (8 teams, 2 groups, 3rd place match) ----
insert into public.tournaments (name, slug, edition, format, max_teams, is_published, settings)
values ('KOTC Groups Test', 'kotc-groups-test', 91, 'groups_knockout', 8, true,
        '{"groups": {"count": 2, "qualifiers_per_group": 2}, "knockout": {"third_place_match": true}}');
insert into public.teams (tournament_id, name, short_name)
select t.id, 'Club ' || g, 'C' || g from public.tournaments t, generate_series(1, 8) g where t.slug = 'kotc-groups-test';

do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-groups-test');
  v_d public.draws;
  v_m public.matches;
  v_a1 uuid; v_a2 uuid; v_b1 uuid; v_b2 uuid;
begin
  v_d := public.perform_draw(v_t, null, jsonb_build_object('seeded_team_ids', jsonb_build_array(tests.team(v_t, 'Club 1'), tests.team(v_t, 'Club 2'))));
  perform tests.assert((v_d.draw_data ->> 'group_count')::int = 2, 'two groups');
  v_d := public.confirm_draw(v_d.id);
  perform tests.assert((select count(*) from public.teams where tournament_id = v_t and group_name = 'A') = 4, 'group A has 4');
  perform tests.assert((select count(distinct group_name) from public.teams where tournament_id = v_t
                        and name in ('Club 1', 'Club 2')) = 2, 'seeded teams in different groups');
  perform tests.assert((select count(*) from public.matches where tournament_id = v_t and stage = 'group') = 12, '12 group matches');
  perform tests.expect_error(format('select public.generate_knockout_from_groups(%L)', v_t), 'knockout too early', 'completed');

  -- play groups: home team wins by (match_number mod 3) + 1
  for v_m in select * from public.matches where tournament_id = v_t and stage = 'group' order by match_number loop
    perform public.set_match_status(v_m.id, 'live');
    perform public.finalize_match(v_m.id, (v_m.match_number % 3) + 1, 0);
  end loop;

  perform public.generate_knockout_from_groups(v_t);
  select team_id into v_a1 from public.standings where tournament_id = v_t and group_name = 'A' and position = 1;
  select team_id into v_a2 from public.standings where tournament_id = v_t and group_name = 'A' and position = 2;
  select team_id into v_b1 from public.standings where tournament_id = v_t and group_name = 'B' and position = 1;
  select team_id into v_b2 from public.standings where tournament_id = v_t and group_name = 'B' and position = 2;
  perform tests.assert(exists (select 1 from public.v_matches where tournament_id = v_t and stage_type = 'semifinal'
                               and home_team_id = v_a1 and away_team_id = v_b2), 'SF: 1A x 2B');
  perform tests.assert(exists (select 1 from public.v_matches where tournament_id = v_t and stage_type = 'semifinal'
                               and home_team_id = v_b1 and away_team_id = v_a2), 'SF: 1B x 2A');
  perform tests.assert((select count(*) from public.v_matches where tournament_id = v_t and stage_type = 'third_place') = 1, '3rd place match');

  for v_m in select m.* from public.v_matches m where m.tournament_id = v_t and m.stage_type = 'semifinal' order by match_number loop
    perform public.set_match_status(v_m.id, 'live');
    perform public.finalize_match(v_m.id, 0, 0, 5, 4);         -- decided on penalties
  end loop;
  perform tests.assert((select home_team_id is not null and away_team_id is not null from public.v_matches
                        where tournament_id = v_t and stage_type = 'third_place'), 'losers sent to 3rd place match');
  perform tests.assert((select home_team_id = v_a1 and away_team_id = v_b1 from public.v_matches
                        where tournament_id = v_t and stage_type = 'final'), 'final: 1A x 1B');

  -- final cannot be played before the 3rd place match? (allowed) — play both
  for v_m in select m.* from public.v_matches m where m.tournament_id = v_t and m.stage_type in ('third_place', 'final') order by round_order loop
    perform public.set_match_status(v_m.id, 'live');
    perform public.finalize_match(v_m.id, 3, 2);
  end loop;
  perform tests.assert((select champion_team_id from public.tournaments where id = v_t) = v_a1, 'champion = winner of final');
  perform tests.assert((select status from public.tournaments where id = v_t) = 'completed', 'completed');
  perform tests.assert((select count(*) from public.v_team_stats where tournament_id = v_t and eliminated) = 3,
                       '3 teams knocked out in knockout stage');

  -- reopening the final is possible (admin), clears the champion, then re-finalize
  perform public.reopen_match((select id from public.v_matches where tournament_id = v_t and stage_type = 'final'), 'Score typo in final');
  perform tests.assert((select champion_team_id from public.tournaments where id = v_t) is null, 'champion cleared');
  perform tests.assert((select status from public.tournaments where id = v_t) = 'live', 'back to live');
  -- reopening a semi is blocked while the final has been played? Final is now paused (started) -> blocked
  perform tests.expect_error(format('select public.reopen_match(%L, %L)',
           (select id from public.v_matches where tournament_id = v_t and stage_type = 'semifinal' order by match_number limit 1),
           'semi change'), 'reopen semi after final started', 'already started');
  perform public.finalize_match((select id from public.v_matches where tournament_id = v_t and stage_type = 'final'), 1, 0);
  perform tests.assert((select champion_team_id from public.tournaments where id = v_t) = v_a1, 'champion restored');
end $$;

-- ---------- HISTORY ---------------------------------------------------
do $$
begin
  perform tests.assert((select count(*) from public.v_tournament_champions where champion_team_id is not null) = 3,
                       'three editions with champions in history');
  perform tests.assert((select count(*) from public.v_player_history where full_name = 'Player One') = 1, 'player history');
  perform tests.assert((select total_tournaments from public.v_admin_dashboard) = 3, 'dashboard counts');
end $$;
reset role;
