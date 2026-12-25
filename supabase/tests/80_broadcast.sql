-- Live broadcast: permissions, clock, merge of commands, sponsors, polls
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
insert into public.tournaments (name, slug, edition, format, max_teams, is_published, status) values ('KOTC Live', 'kotc-live', 80, 'league', 4, true, 'live');
insert into public.teams (tournament_id, name, short_name) select id, x.n, x.s from public.tournaments, (values ('Live A', 'LVA'), ('Live B', 'LVB')) x(n, s) where slug = 'kotc-live';
insert into public.matches (tournament_id, home_team_id, away_team_id, stage, match_number)
  select id, tests.team(id, 'Live A'), tests.team(id, 'Live B'), 'league', 1 from public.tournaments where slug = 'kotc-live';
select set_config('t.live', (select id::text from public.tournaments where slug = 'kotc-live'), false) \gset ignored_
do $$
declare v_t uuid := current_setting('t.live')::uuid; v_b public.broadcasts; v_j jsonb; v_old uuid; v_m uuid; v_p uuid;
begin
  v_b := public.ensure_broadcast(v_t);
  perform tests.assert((public.ensure_broadcast(v_t)).id = v_b.id, 'ensure_broadcast is idempotent');
  select id into v_m from public.matches where tournament_id = v_t;
  perform public.broadcast_select_match(v_t, v_m);
  perform tests.expect_error(format('select public.broadcast_select_match(%L, %L)', v_t, (select id from public.matches where tournament_id <> v_t limit 1)),
                             'match of another edition', 'Match not found');
  -- merge + ttl
  perform public.broadcast_patch(v_t, '{"scene": "halftime"}');
  v_b := public.broadcast_patch(v_t, '{"lower": {"title": "Narrador", "ttl": 8}}', '{"accent": "#C9A227"}');
  perform tests.assert(v_b.state ->> 'scene' = 'halftime' and v_b.state ->> 'period' = '1T', 'commands are merged, not replaced');
  perform tests.assert((v_b.state #>> '{lower,until}')::timestamptz > now() and v_b.state #> '{lower,ttl}' is null, 'ttl becomes until');
  -- clock
  v_b := public.broadcast_clock(v_t, 'set', 60000);
  v_b := public.broadcast_clock(v_t, 'start'); perform pg_sleep(0.3);
  v_b := public.broadcast_clock(v_t, 'pause');
  perform tests.assert(v_b.clock_base_ms between 60250 and 62000 and v_b.clock_started_at is null, 'clock accumulates while running');
  v_b := public.broadcast_clock(v_t, 'adjust', -999999);
  perform tests.assert(v_b.clock_base_ms = 0, 'clock never negative');
  -- goal reaches the graphics page
  perform public.set_match_status(v_m, 'live');
  perform public.add_match_event(v_m, tests.team(v_t, 'Live A'), 'goal');
  insert into public.sponsors (tournament_id, name, seconds) values (v_t, 'Padaria', 8), (v_t, 'Oficina', 12);
  update public.sponsors set is_active = false where name = 'Oficina';
  insert into storage.objects (bucket_id, name) values ('broadcast-media', v_t || '/logo.png');
  v_j := public.get_broadcast(v_b.output_key);
  perform tests.assert((v_j #>> '{match,home,score}')::int = 1 and jsonb_array_length(v_j -> 'events') = 1, 'goal on the graphics');
  perform tests.assert(jsonb_array_length(v_j -> 'sponsors') = 1, 'only active sponsors');
  -- key rotation
  v_old := v_b.output_key; perform public.rotate_broadcast_key(v_t);
  perform tests.assert(public.get_broadcast(v_old) is null, 'old link stops working');
  -- polls
  insert into public.polls (tournament_id, question, options) values (v_t, 'Craque do jogo', '[{"label": "Ana"}, {"label": "Bia"}]') returning id into v_p;
  perform tests.expect_error(format('select public.vote_poll(%L, 0, gen_random_uuid())', v_p), 'vote before opening', 'closed');
  perform public.open_poll(v_p, 10);
  perform set_config('t.poll', v_p::text, false);
  insert into public.polls (tournament_id, question, options) values (v_t, 'Outra', '[{"label": "A"}, {"label": "B"}]');
  perform tests.expect_error(format('update public.polls set status = ''open'' where id = %L', v_p), 'direct poll update', 'permission denied');
  perform tests.expect_error(format('select public.record_chat_votes(%L, ''[]'')', v_p), 'chat votes from a user', 'permission denied');
end $$;
reset role;

-- Audience (no login)
select set_config('request.jwt.claims', '{"role": "anon"}', false) \gset ignored_
select set_config('request.headers', '{"cf-connecting-ip": "203.0.113.9"}', false) \gset ignored_
set role anon;
do $$
declare v_p uuid := current_setting('t.poll')::uuid; v_voter uuid := gen_random_uuid(); v_j jsonb;
begin
  v_j := public.vote_poll(v_p, 1, v_voter);
  perform tests.assert((v_j ->> 'accepted')::boolean and (v_j #>> '{options,1,votes}')::int = 1, 'vote counted');
  v_j := public.vote_poll(v_p, 0, v_voter);
  perform tests.assert(not (v_j ->> 'accepted')::boolean and (v_j ->> 'total')::int = 1, 'second vote ignored');
  perform tests.expect_error(format('select public.vote_poll(%L, 7, gen_random_uuid())', v_p), 'invalid option', 'Invalid vote');
  for i in 1..59 loop perform public.vote_poll(v_p, 0, gen_random_uuid()); end loop;
  perform tests.expect_error(format('select public.vote_poll(%L, 0, gen_random_uuid())', v_p), 'flood from one network', 'Too many votes');
  v_j := public.get_live_page('kotc-live');
  perform tests.assert(v_j #>> '{poll,question}' = 'Craque do jogo' and (v_j #>> '{match,home,score}')::int = 1, 'public live page');
  perform tests.assert(v_j::text not like '%output_key%', 'public page never exposes the output key');
  perform tests.expect_error('select * from public.broadcasts', 'anon reading broadcasts', 'permission denied');
  perform tests.expect_error('select * from public.sponsors', 'anon reading sponsors', 'permission denied');
  perform tests.expect_error('select * from public.poll_votes', 'anon reading votes', 'permission denied');
  perform tests.expect_error(format('select public.broadcast_patch(%L, ''{}'')', current_setting('t.live')), 'anon running the broadcast', 'permission denied');
end $$;
reset role;

set role service_role;
do $$
declare v_p uuid := current_setting('t.poll')::uuid;
begin
  perform tests.assert(public.record_chat_votes(v_p, '[{"channel": "a", "option": 0}, {"channel": "a", "option": 1}, {"channel": "b", "option": 9}, {"channel": "c", "option": 1}]') = 2,
                       'one chat vote per channel, invalid options dropped');
end $$;
reset role;

-- A captain is not crew
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('captain2@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
do $$
declare v_t uuid := current_setting('t.live')::uuid;
begin
  perform tests.assert((select count(*) from public.broadcasts) = 0, 'captain does not see the output key');
  perform tests.expect_error(format('select public.broadcast_clock(%L, ''start'')', v_t), 'captain running the clock', 'not allowed');
  perform tests.expect_error(format('insert into public.sponsors (tournament_id, name) values (%L, ''Hack'')', v_t), 'captain creating sponsors', 'row-level security');
  perform tests.expect_error(format('insert into storage.objects (bucket_id, name) values (''broadcast-media'', ''%s/x.png'')', v_t), 'captain uploading artwork', 'row-level security');
end $$;
reset role;
select set_config('request.headers', '', false) \gset ignored_
