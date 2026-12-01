-- =====================================================================
-- Real format of Kings of the Court — Edition 1 (Dec 20, Framingham MA):
-- 12 teams, 4 groups of 3, top 2 advance, QF/SF/Final with the official
-- pairings and the official time table.
-- =====================================================================
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;

insert into public.tournaments (name, slug, edition, format, max_teams, is_published, start_date, end_date, venue, registration_fee, settings)
values ('KOTC Edition 1 format', 'kotc-format-test', 95, 'groups_knockout', 12, false, '2026-12-20', '2026-12-20',
        '10 Roxanna St, Framingham, MA 01702', 1000,
  '{"timezone": "America/New_York", "courts": 1, "court_names": ["Quadra 1"], "daily_start_time": "09:00", "daily_end_time": "20:00",
    "min_rest_minutes": 10,
    "groups": {"count": 4, "qualifiers_per_group": 2},
    "knockout": {"third_place_match": false,
      "pairings": [{"code": "QF1", "home": "1A", "away": "2B"}, {"code": "QF2", "home": "1B", "away": "2A"},
                   {"code": "QF3", "home": "1C", "away": "2D"}, {"code": "QF4", "home": "1D", "away": "2C"}],
      "next_round": [["QF1", "QF3"], ["QF2", "QF4"]]},
    "stage_timing": {"group": {"slot_minutes": 20, "gap_minutes": 10},
                     "quarterfinal": {"slot_minutes": 20, "gap_minutes": 10, "gap_before_minutes": 20},
                     "semifinal": {"slot_minutes": 20, "gap_minutes": 30, "gap_before_minutes": 30},
                     "final": {"slot_minutes": 30, "gap_before_minutes": 30}}}');
insert into public.teams (tournament_id, name, short_name)
select t.id, 'Equipe ' || g, 'E' || g from public.tournaments t, generate_series(1, 12) g where t.slug = 'kotc-format-test';

do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-format-test');
  v_d public.draws;
  v_m record;
  t text;
  v_q record;
begin
  v_d := public.perform_draw(v_t);
  v_d := public.confirm_draw(v_d.id);
  perform tests.assert((select count(*) from public.teams where tournament_id = v_t and group_name = 'A') = 3, '3 teams per group');
  perform tests.assert((select count(*) from public.matches where tournament_id = v_t) = 12, '12 group matches');
  perform tests.assert((select array_agg(distinct group_name) from public.matches where tournament_id = v_t and match_number between 1 and 3) = array['A'],
                       'matches 1-3 are group A');
  perform tests.assert((select array_agg(distinct group_name) from public.matches where tournament_id = v_t and match_number between 10 and 12) = array['D'],
                       'matches 10-12 are group D');

  perform public.generate_schedule(v_t, '2026-12-20 09:00:00-05');
  for v_m in select match_number, to_char(scheduled_at at time zone 'America/New_York', 'HH24:MI') hm from public.matches where tournament_id = v_t order by match_number loop
    t := case v_m.match_number when 1 then '09:00' when 2 then '09:30' when 12 then '14:30' else null end;
    if t is not null then perform tests.assert(v_m.hm = t, format('game %s at %s (got %s)', v_m.match_number, t, v_m.hm)); end if;
  end loop;

  -- play the groups: home team wins
  for v_m in select * from public.matches where tournament_id = v_t order by match_number loop
    perform public.set_match_status(v_m.id, 'live');
    perform public.finalize_match(v_m.id, (v_m.match_number % 3) + 1, 0);
  end loop;

  perform public.generate_knockout_from_groups(v_t);
  perform tests.assert((select count(*) from public.matches where tournament_id = v_t and stage = 'knockout') = 7, 'QF + SF + F = 7');
  -- QF1 = game 13 = 1A x 2B ... QF4 = game 16 = 1D x 2C
  for v_q in select * from (values (13, 'A', 'B'), (14, 'B', 'A'), (15, 'C', 'D'), (16, 'D', 'C')) x(n, g1, g2) loop
    perform tests.assert(exists (
      select 1 from public.matches m
      join public.standings h on h.team_id = m.home_team_id and h.position = 1 and h.group_name = v_q.g1
      join public.standings a on a.team_id = m.away_team_id and a.position = 2 and a.group_name = v_q.g2
      where m.tournament_id = v_t and m.match_number = v_q.n), format('game %s = 1%s x 2%s', v_q.n, v_q.g1, v_q.g2));
  end loop;
  -- SF1 (game 17) = winners of QF1 (13) and QF3 (15); SF2 (18) = QF2 (14) x QF4 (16); final = 19
  perform tests.assert((select n.match_number from public.matches q join public.matches n on n.id = q.next_match_id
                        where q.tournament_id = v_t and q.match_number = 13) =
                       (select n.match_number from public.matches q join public.matches n on n.id = q.next_match_id
                        where q.tournament_id = v_t and q.match_number = 15), 'QF1 and QF3 meet in the same semi');
  perform tests.assert((select n.match_number from public.matches q join public.matches n on n.id = q.next_match_id
                        where q.tournament_id = v_t and q.match_number = 14) =
                       (select n.match_number from public.matches q join public.matches n on n.id = q.next_match_id
                        where q.tournament_id = v_t and q.match_number = 16), 'QF2 and QF4 meet in the same semi');
  perform tests.assert((select n.match_number from public.matches q join public.matches n on n.id = q.next_match_id
                        where q.tournament_id = v_t and q.match_number = 13) = 17, 'SF1 is game 17');
  perform tests.assert((select home_source from public.matches where tournament_id = v_t and match_number = 17) = 'Vencedor Jogo 13'
                       and (select away_source from public.matches where tournament_id = v_t and match_number = 17) = 'Vencedor Jogo 15', 'SF1 labels');

  -- knockout calendar continues after the groups, with the official gaps
  perform public.generate_schedule(v_t, '2026-12-20 09:00:00-05');
  for v_q in select * from (values (13, '15:10'), (14, '15:40'), (16, '16:40'), (17, '17:30'), (18, '18:20'), (19, '19:10')) x(n, hm) loop
    perform tests.assert((select to_char(scheduled_at at time zone 'America/New_York', 'HH24:MI') from public.matches
                          where tournament_id = v_t and match_number = v_q.n) = v_q.hm,
                         format('game %s at %s (got %s)', v_q.n, v_q.hm, (select to_char(scheduled_at at time zone 'America/New_York', 'HH24:MI') from public.matches where tournament_id = v_t and match_number = v_q.n)));
  end loop;
end $$;
reset role;
