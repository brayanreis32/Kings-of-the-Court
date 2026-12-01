-- Assists on goals: validation, ranking and player stats
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
insert into public.tournaments (name, slug, edition, format, max_teams, is_published) values ('KOTC Assists', 'kotc-assists', 97, 'league', 2, true);
insert into public.teams (tournament_id, name, short_name) select id, x.n, x.s from public.tournaments, (values ('Reds', 'RED'), ('Blues', 'BLU')) x(n, s) where slug = 'kotc-assists';
do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-assists');
  v_red uuid := tests.team(v_t, 'Reds'); v_blue uuid := tests.team(v_t, 'Blues');
  v_ten uuid; v_seven uuid; v_blue9 uuid; v_m public.matches;
begin
  v_ten := (public.add_participant(v_red, 'Red Ten', null, 10) ->> 'player_id')::uuid;
  v_seven := (public.add_participant(v_red, 'Red Seven', null, 7) ->> 'player_id')::uuid;
  v_blue9 := (public.add_participant(v_blue, 'Blue Nine', null, 9) ->> 'player_id')::uuid;
  perform public.confirm_draw((public.perform_draw(v_t)).id);
  select * into v_m from public.matches where tournament_id = v_t;
  perform public.set_match_status(v_m.id, 'live');
  perform public.add_match_event(v_m.id, v_red, 'goal', v_ten, 5, null, v_seven);
  perform public.add_match_event(v_m.id, v_red, 'goal', v_seven, 9, null, v_ten);
  perform public.add_match_event(v_m.id, v_red, 'goal', v_ten, 12, null, v_seven);
  perform tests.expect_error(format('select public.add_match_event(%L, %L, %L, %L, 14, null, %L)', v_m.id, v_red, 'goal', v_ten, v_ten), 'self assist', 'own goal');
  perform tests.expect_error(format('select public.add_match_event(%L, %L, %L, %L, 14, null, %L)', v_m.id, v_red, 'goal', v_ten, v_blue9), 'assist from other team', 'roster');
  perform tests.expect_error(format('select public.add_match_event(%L, %L, %L, %L, 14, null, %L)', v_m.id, v_red, 'yellow_card', v_ten, v_seven), 'assist on a card', 'goals');
  perform tests.assert((select assists from public.v_top_assists where player_id = v_seven) = 2 and
                       (select rank from public.v_top_assists where player_id = v_seven) = 1, 'Red Seven leads assists');
  perform tests.assert((select goals from public.v_player_stats where player_id = v_ten) = 2 and
                       (select assists from public.v_player_stats where player_id = v_ten) = 1, 'player stats goals + assists');
  perform tests.assert((select assist_player_name from public.v_match_events where match_id = v_m.id and minute = 5) = 'Red Seven', 'event shows assist');
  perform tests.assert((select home_score + away_score from public.matches where id = v_m.id) = 3, 'score counted');
end $$;
reset role;
