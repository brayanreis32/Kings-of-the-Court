-- =====================================================================
-- Knockout with 10 teams: draw, bracket (preliminary + direct QF entries),
-- calendar, results, penalties, reopen, champion — plus role security.
-- =====================================================================

-- ---------- ADMIN ----------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;

insert into public.tournaments (name, slug, edition, format, max_teams, is_published, status, start_date, end_date, venue, settings)
values ('Kings of the Court — Edition 1', 'kotc-edition-1', 1, 'knockout', 10, true, 'registration', '2026-12-05', '2026-12-06',
        'Arena Central',
        '{"match_duration_minutes": 20, "half_time_minutes": 5, "break_between_matches_minutes": 5,
          "min_rest_minutes": 30, "courts": 2, "court_names": ["Quadra A", "Quadra B"],
          "daily_start_time": "09:00", "daily_end_time": "21:00", "timezone": "America/Sao_Paulo",
          "points": {"win": 3, "draw": 1, "loss": 0}, "knockout": {"third_place_match": false},
          "max_players_per_team": 12, "captains_can_add_players": true, "auto_score_from_events": true}'::jsonb);

insert into public.teams (tournament_id, name, short_name)
select t.id, 'Team ' || lpad(g::text, 2, '0'), 'T' || lpad(g::text, 2, '0')
from public.tournaments t, generate_series(1, 10) g where t.slug = 'kotc-edition-1';

do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-edition-1');
  v_draw public.draws;
  v_res jsonb;
  v_direct uuid[];
  v_n int;
begin
  perform public.set_user_role(tests.uid('operator@kotc.test'), 'operator', 'match-day operator');
  perform public.set_team_captain(tests.team(v_t, 'Team 01'), null, 'captain1@kotc.test');
  perform public.set_team_captain(tests.team(v_t, 'Team 02'), null, 'captain2@kotc.test');
  insert into public.team_private (team_id, contact_email, notes) values
    (tests.team(v_t, 'Team 01'), 'team1@x.com', 'private note 1'),
    (tests.team(v_t, 'Team 02'), 'team2@x.com', 'private note 2');

  v_res := public.add_participant(tests.team(v_t, 'Team 01'), 'Player One', 'player1@kotc.test', 10, 'forward');
  perform tests.assert(v_res ->> 'profile_id' = tests.uid('player1@kotc.test')::text, 'existing account linked directly');
  v_res := public.add_participant(tests.team(v_t, 'Team 01'), 'Future Player', 'future@kotc.test', 7, 'defender');
  perform tests.assert((v_res ->> 'needs_invite_email')::boolean, 'new e-mail creates an invitation');
  perform public.add_participant(tests.team(v_t, 'Team 07'), 'Seven Striker', 'seven@kotc.test', 9, 'forward');
  perform public.add_participant(tests.team(v_t, 'Team 08'), 'Eight Striker', null, 9, 'forward');
  perform public.add_participant(tests.team(v_t, 'Team 09'), 'Nine Striker', null, 9, 'forward');
  perform public.add_participant(tests.team(v_t, 'Team 10'), 'Ten Striker', null, 9, 'forward');

  -- duplicate jersey in the same team is rejected
  perform tests.expect_error(format($q$select public.add_participant(%L, 'Dup', null, 10)$q$, tests.team(v_t, 'Team 01')),
                             'duplicate jersey number');

  -- DRAW with 6 direct entries into the quarter-finals
  select array_agg(tests.team(v_t, 'Team 0' || g)) into v_direct from generate_series(1, 6) g;
  v_draw := public.perform_draw(v_t, null, jsonb_build_object('bye_team_ids', to_jsonb(v_direct)));
  perform tests.assert(v_draw.status = 'pending', 'draw pending');
  perform tests.assert(jsonb_array_length(v_draw.draw_data -> 'first_round') = 2, '2 preliminary matches');
  perform tests.assert(jsonb_array_length(v_draw.draw_data -> 'direct_entries') = 6, '6 direct entries');
  perform tests.assert((select bool_and(x::uuid = any (v_direct)) from jsonb_array_elements_text(v_draw.draw_data -> 'direct_entries') x),
                       'the chosen teams got the byes');
  perform tests.assert((select count(distinct x) from jsonb_array_elements_text(v_draw.draw_data -> 'seed_order') x) = 10,
                       'no repeated teams in the draw');

  -- a second active draw is refused; draw data cannot be edited
  perform tests.expect_error(format('select public.perform_draw(%L)', v_t), 'second active draw', 'already an active');
  perform tests.expect_error(format($q$update public.draws set draw_data = '{}' where id = %L$q$, v_draw.id),
                             'clients cannot edit draws directly', 'permission denied');
end $$;

do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-edition-1');
  v_draw public.draws := (select d from public.draws d where d.tournament_id = v_t and status = 'pending');
  v_prelim int; v_total int;
begin
  v_draw := public.confirm_draw(v_draw.id);
  perform tests.assert(v_draw.status = 'confirmed', 'draw confirmed');
  select count(*) into v_total from public.matches where tournament_id = v_t;
  perform tests.assert(v_total = 9, 'bracket for 10 teams has 9 matches, got ' || v_total);
  select count(*) into v_prelim from public.v_matches where tournament_id = v_t and stage_type = 'preliminary';
  perform tests.assert(v_prelim = 2, 'two preliminary matches');
  perform tests.assert((select count(*) from public.v_matches where tournament_id = v_t and stage_type = 'quarterfinal') = 4, '4 QF');
  perform tests.assert((select count(*) from public.v_matches where tournament_id = v_t and stage_type = 'quarterfinal'
                        and home_team_id is not null and away_team_id is not null) = 2, 'two QF already complete (direct vs direct)');
  perform tests.assert(not exists (select 1 from public.v_matches m where m.tournament_id = v_t and m.stage_type = 'preliminary'
                        and exists (select 1 from public.teams t where t.id in (m.home_team_id, m.away_team_id) and t.seed <= 6)),
                       'direct-entry teams do not play the preliminary');
  perform tests.assert((select count(*) from public.matches where tournament_id = v_t and away_source like 'Vencedor Jogo %'
                        or home_source like 'Vencedor Jogo %') >= 2, 'TBD slots labelled');
  perform tests.assert((select status from public.tournaments where id = v_t) = 'ready', 'tournament ready after draw');

  v_draw := public.publish_draw(v_draw.id);
  perform tests.assert(v_draw.status = 'published', 'draw published');

  -- calendar: 2 courts, 30 min rest, feeders before dependants
  perform public.generate_schedule(v_t, '2026-12-05 09:00:00-03');
  perform tests.assert(not exists (select 1 from public.matches where tournament_id = v_t and scheduled_at is null), 'all scheduled');
  perform tests.assert(not exists (
    select 1 from public.matches a join public.matches b on a.id < b.id and a.tournament_id = b.tournament_id
     and a.venue = b.venue and a.scheduled_at < b.scheduled_at + interval '25 min' and b.scheduled_at < a.scheduled_at + interval '25 min'
    where a.tournament_id = v_t), 'no court overlap');
  perform tests.assert(not exists (
    select 1 from public.matches f join public.matches n on n.id = f.next_match_id
    where f.tournament_id = v_t and n.scheduled_at < f.scheduled_at + interval '25 min' + interval '30 min'), 'rest + feeder order respected');
  perform tests.assert(not exists (
    select 1 from public.matches m where m.tournament_id = v_t
      and ((m.scheduled_at at time zone 'America/Sao_Paulo')::time < '09:00' or
           ((m.scheduled_at + interval '25 min') at time zone 'America/Sao_Paulo')::time > '21:00')), 'daily window respected');
end $$;

-- ---------- OPERATOR: match day -------------------------------------
reset role;
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('operator@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;

do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-edition-1');
  v_p1 public.v_matches; v_p2 public.v_matches;
  v_m public.matches;
  v_seven uuid := (select id from public.players where full_name = 'Seven Striker');
  v_e public.match_events;
  v_qf public.matches;
begin
  select * into v_p1 from public.v_matches where tournament_id = v_t and stage_type = 'preliminary' order by match_number limit 1;
  select * into v_p2 from public.v_matches where tournament_id = v_t and stage_type = 'preliminary' order by match_number desc limit 1;

  perform tests.expect_error(format($q$select public.add_match_event(%L, %L, 'goal')$q$, v_p1.id, v_p1.home_team_id),
                             'event before kick-off', 'live or paused');
  v_m := public.set_match_status(v_p1.id, 'live');
  perform tests.assert(v_m.home_score = 0 and v_m.away_score = 0, 'kick-off sets 0x0');
  perform tests.assert((select status from public.tournaments where id = v_t) = 'live', 'tournament live');
  perform public.add_match_event(v_p1.id, v_p1.home_team_id, 'goal', null, 3);
  v_e := public.add_match_event(v_p1.id, v_p1.away_team_id, 'own_goal',
            (select player_id from public.team_rosters where team_id = v_p1.away_team_id limit 1), 8);
  perform public.add_match_event(v_p1.id, v_p1.away_team_id, 'yellow_card', null, 12);
  select * into v_m from public.matches where id = v_p1.id;
  perform tests.assert(v_m.home_score = 2 and v_m.away_score = 0, 'goal + own goal counted for home: ' || v_m.home_score || 'x' || v_m.away_score);
  perform public.remove_match_event(v_e.id, 'wrong player');
  select * into v_m from public.matches where id = v_p1.id;
  perform tests.assert(v_m.home_score = 1, 'removing own goal decrements home');

  -- event for a player not in the roster is rejected
  perform tests.expect_error(format($q$select public.add_match_event(%L, %L, 'goal', %L)$q$, v_p1.id, v_p1.home_team_id,
                                    (select id from public.players where full_name = 'Player One')),
                             'player from another team', 'not in the roster');
  perform tests.expect_error(format('select public.update_match_score(%L, 0, 0)', v_p1.id), 'score below registered goals', 'lower');
  perform public.set_match_status(v_p1.id, 'paused');
  v_m := public.finalize_match(v_p1.id, 3, 1);
  perform tests.assert(v_m.status = 'completed' and v_m.winner_team_id = v_p1.home_team_id, 'prelim 1 finalized');
  select * into v_qf from public.matches where id = v_m.next_match_id;
  perform tests.assert(v_m.winner_team_id in (v_qf.home_team_id, v_qf.away_team_id), 'winner advanced to QF');

  -- finalized matches are locked
  perform tests.expect_error(format('select public.update_match_score(%L, 5, 5)', v_p1.id), 'edit finalized score');
  perform tests.expect_error(format('select public.reopen_match(%L, %L)', v_p1.id, 'operator wants to reopen'),
                             'operator reopening', 'administrators');

  -- tie in knockout requires penalties
  perform public.set_match_status(v_p2.id, 'live');
  perform public.add_match_event(v_p2.id, v_p2.home_team_id, 'goal',
            (select player_id from public.team_rosters where team_id = v_p2.home_team_id limit 1), 15);
  perform tests.expect_error(format('select public.finalize_match(%L, 1, 1)', v_p2.id), 'tie without shoot-out', 'penalty');
  v_m := public.finalize_match(v_p2.id, 1, 1, 4, 3);
  perform tests.assert(v_m.decided_by = 'penalties' and v_m.winner_team_id = v_m.home_team_id, 'penalties decide');

  perform public.request_match_reopen(v_p2.id, 'Penalty count was wrong');
end $$;

-- ---------- CAPTAIN: cannot touch results / other teams ---------------
reset role;
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('captain1@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;

do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-edition-1');
  v_m uuid := (select id from public.matches where tournament_id = v_t and status = 'completed' limit 1);
  v_n int;
begin
  perform tests.assert((select role from public.profiles where id = auth.uid()) = 'captain', 'captain role granted');
  update public.matches set home_score = 99 where id = v_m;
  get diagnostics v_n = row_count;
  perform tests.assert(v_n = 0, 'captain cannot update a match');
  perform tests.expect_error(format('select public.finalize_match(%L, 9, 0)', v_m), 'captain finalizing', 'cannot');
  perform tests.expect_error(format('select public.set_match_status(%L, %L)', v_m, 'live'), 'captain status change', 'cannot');
  perform tests.expect_error('insert into public.standings (tournament_id, team_id) values (gen_random_uuid(), gen_random_uuid())',
                             'captain writing standings');
  perform tests.expect_error(format('select public.cancel_draw(%L, %L)',
                                    (select id from public.draws where tournament_id = v_t limit 1), 'captain cancels draw'),
                             'captain cancelling draw', 'administrators');
  perform tests.expect_error(format($q$update public.profiles set role = 'admin' where id = %L$q$, auth.uid()),
                             'self promotion', 'administrators');
  perform tests.assert((select count(*) from public.team_private) = 1, 'captain sees only own team private data');
  perform tests.assert((select notes from public.team_private) = 'private note 1', 'own team note visible');
  perform tests.assert((select count(*) from public.audit_logs) = 0, 'captain cannot read audit');
  perform tests.assert((select count(*) from public.get_team_participants(tests.team(v_t, 'Team 01'))) = 2, 'own participants');
  perform tests.assert((select access_status from public.get_team_participants(tests.team(v_t, 'Team 01'))
                        where full_name = 'Player One') = 'active', 'linked account shows as active');
  perform tests.assert((select access_status from public.get_team_participants(tests.team(v_t, 'Team 01'))
                        where full_name = 'Future Player') = 'invited', 'pending invitation shows as invited');
  perform tests.expect_error(format('select * from public.get_team_participants(%L)', tests.team(v_t, 'Team 02')),
                             'other team participants', 'not allowed');
  -- captain can add a player to own team (allowed by settings) but not to others
  perform public.add_participant(tests.team(v_t, 'Team 01'), 'Captain Added', 'added@kotc.test', 11);
  perform tests.expect_error(format($q$select public.add_participant(%L, 'Intruder', null, 44)$q$, tests.team(v_t, 'Team 02')),
                             'add to other team', 'not allowed');
  perform tests.expect_error(format($q$select public.remove_roster_entry(%L, 'captain removal')$q$,
                                    (select id from public.team_rosters where team_id = tests.team(v_t, 'Team 01') limit 1)),
                             'captain removing directly', 'administrators');
  perform public.request_roster_change(tests.team(v_t, 'Team 01'), 'change_jersey',
            (select id from public.players where full_name = 'Future Player'), '{"jersey_number": 77}', 'prefers 77');
  perform tests.assert(public.get_my_context() ->> 'home' = 'captain_dashboard', 'captain routed to captain area');
end $$;

-- ---------- PLAYER ----------------------------------------------------
reset role;
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('player1@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
do $$
declare v_n int; v_ctx jsonb := public.get_my_context();
begin
  perform tests.assert(v_ctx ->> 'home' = 'player_dashboard', 'player routed to player area');
  perform tests.assert(jsonb_array_length(v_ctx -> 'participations') = 1, 'player participation visible');
  perform tests.assert((v_ctx -> 'participations' -> 0 ->> 'jersey_number')::int = 10, 'jersey in context');
  perform tests.expect_error('update public.standings set points = 100', 'player changing standings', 'permission denied');
  perform tests.expect_error('delete from public.audit_logs', 'player deleting audit logs');
  perform tests.assert((select count(*) from public.team_private) = 0, 'player sees no team private data');
  perform tests.assert((select count(*) from public.player_private) = 1, 'player sees only own private data');
  perform tests.expect_error($q$update public.players set full_name = 'Hacker' where profile_id = auth.uid()$q$,
                             'player renaming himself', 'photo');
  update public.players set photo_url = 'https://cdn/me.png' where profile_id = auth.uid();
  perform tests.assert((select photo_url from public.players where profile_id = auth.uid()) = 'https://cdn/me.png', 'player updates own photo');
end $$;

-- ---------- ANONYMOUS PUBLIC PORTAL ----------------------------------
reset role;
select set_config('request.jwt.claims', '', false) \gset ignored_
set role anon;
do $$ begin
  perform tests.assert((select count(*) from public.v_matches where tournament_slug = 'kotc-edition-1') = 9, 'public sees matches');
  perform tests.assert((select count(*) from public.draws where status = 'published') = 1, 'public sees published draw');
  perform tests.assert((select count(*) from public.player_private) = 0, 'public cannot see personal data');
  perform tests.assert((select count(*) from public.team_private) = 0, 'public cannot see team contacts');
  perform tests.assert((select count(*) from public.profiles) = 0, 'public cannot list profiles');
  perform tests.assert((select count(*) from public.v_top_scorers) >= 1, 'public top scorers');
  perform tests.expect_error('select public.get_my_context()', 'anon calling RPC', 'permission denied');
end $$;

-- ---------- ADMIN: reopen request, finish the tournament --------------
reset role;
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-edition-1');
  v_req public.match_reopen_requests := (select r from public.match_reopen_requests r where status = 'pending');
  v_m public.matches;
  v_qf public.matches;
  v_round text;
  v_ch public.v_tournament_champions;
begin
  perform public.review_roster_change((select id from public.roster_change_requests where status = 'pending'), true, 'ok');
  perform tests.assert((select jersey_number from public.v_player_stats where player_name = 'Future Player') = 77, 'request applied');

  perform public.review_match_reopen(v_req.id, true, 'confirmed with referee');
  select * into v_m from public.matches where id = v_req.match_id;
  perform tests.assert(v_m.status = 'paused' and v_m.winner_team_id is null, 'match reopened');
  select * into v_qf from public.matches where id = v_m.next_match_id;
  perform tests.assert(not (v_m.home_team_id = any (array[v_qf.home_team_id, v_qf.away_team_id])) or v_qf.home_team_id is null or v_qf.away_team_id is null,
                       'winner removed from next match');
  perform tests.assert(exists (select 1 from public.audit_logs where action = 'match.reopened' and reason like 'Penalty count%'),
                       'reopen audited with reason');
  v_m := public.finalize_match(v_m.id, 1, 1, 2, 4);
  perform tests.assert(v_m.winner_team_id = v_m.away_team_id, 'corrected winner after reopen');

  -- draw can no longer be cancelled once matches were played
  perform tests.expect_error(format($q$select public.cancel_draw(%L, 'trying late cancel')$q$,
                                    (select id from public.draws where tournament_id = v_t)), 'late draw cancel', 'can no longer');

  -- play the rest: home team always wins 2-0
  for v_round in select unnest(array['quarterfinal', 'semifinal', 'final']) loop
    for v_m in select m.* from public.matches m join public.tournament_rounds r on r.id = m.round_id
               where m.tournament_id = v_t and r.stage_type = v_round order by m.match_number loop
      perform public.set_match_status(v_m.id, 'live');
      perform public.finalize_match(v_m.id, 2, 0);
    end loop;
  end loop;

  select * into v_ch from public.v_tournament_champions where tournament_id = v_t;
  perform tests.assert(v_ch.champion_team_id is not null, 'champion defined');
  perform tests.assert(v_ch.runner_up_team_id is not null and v_ch.runner_up_team_id <> v_ch.champion_team_id, 'runner-up defined');
  perform tests.assert((select status from public.tournaments where id = v_t) = 'completed', 'tournament completed');
  perform tests.assert((select champion_team_id from public.tournaments where id = v_t) = v_ch.champion_team_id, 'champion stored');
  perform tests.assert(v_ch.top_scorer_player_id is not null, 'top scorer award');
  perform tests.assert((select count(*) from public.tournament_rounds where tournament_id = v_t and status = 'completed') = 4,
                       'all rounds completed');

  -- audit trail
  perform tests.assert((select count(*) from public.audit_logs where action = 'match.finalized') >= 9, 'finalizations audited');
  perform tests.assert(exists (select 1 from public.audit_logs where action = 'draw.confirmed'), 'draw audited');
  perform tests.assert(exists (select 1 from public.audit_logs where entity_type = 'profile' and action = 'update'), 'role change audited');
  perform tests.expect_error('delete from public.audit_logs', 'admin deleting audit logs');
  perform tests.expect_error('update public.audit_logs set reason = ''x''', 'admin editing audit logs');

  perform public.set_award(v_t, 'best_player', (select id from public.players where full_name = 'Seven Striker'));
  perform tests.assert((select best_player_name from public.v_tournament_champions where tournament_id = v_t) = 'Seven Striker', 'best player');
  perform tests.assert((select completed_matches from public.v_tournament_stats where tournament_id = v_t) = 9, 'stats');
end $$;

-- ---------- STAFF INVITATION + NEW ACCOUNT ACTIVATION ------------------
do $$ begin
  perform public.create_staff_invitation('newop@kotc.test', 'operator');
end $$;
reset role;
select set_config('request.jwt.claims', '', false) \gset ignored_
insert into auth.users (email) values ('newop@kotc.test'), ('future@kotc.test');
do $$ begin
  perform tests.assert((select role from public.profiles where email = 'newop@kotc.test') = 'operator', 'staff invite applied');
  perform tests.assert((select profile_id from public.players where full_name = 'Future Player') = tests.uid('future@kotc.test'),
                       'invited player linked on sign-up');
  perform tests.assert((select status from public.invitations where email = 'future@kotc.test') = 'accepted', 'invitation accepted');
end $$;
