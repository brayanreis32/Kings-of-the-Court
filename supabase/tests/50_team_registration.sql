-- =====================================================================
-- Public team registration + Zelle payments
-- =====================================================================
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
insert into public.tournaments (name, slug, edition, format, max_teams, is_published, status, registration_fee, settings)
values ('KOTC Registration Test', 'kotc-reg-test', 96, 'groups_knockout', 2, true, 'draft', 1000,
        '{"registration": {"open": false, "zelle": "000-000-0000", "min_deposit_percent": 25}, "max_players_per_team": 5}');
reset role;

-- registration page info works without login
select set_config('request.jwt.claims', '', false) \gset ignored_
set role anon;
do $$ begin
  perform tests.assert((public.get_registration_info('kotc-reg-test') ->> 'open')::boolean = false, 'closed registration reported');
  perform tests.assert((public.get_registration_info('kotc-reg-test') ->> 'min_deposit_percent')::numeric = 25, 'deposit percent');
  perform tests.expect_error($q$select public.register_team_service(gen_random_uuid(), '{}')$q$, 'anon cannot register directly', 'permission denied');
end $$;
reset role;

-- the Edge Function runs as service_role after creating the auth user
insert into auth.users (email, raw_user_meta_data) values ('cap.lions@kotc.test', '{"full_name": "Cap Lions"}'),
                                                           ('cap.eagles@kotc.test', '{}'), ('cap.late@kotc.test', '{}');
set role service_role;
do $$
declare v_res jsonb;
begin
  perform tests.expect_error(format($q$select public.register_team_service(%L, '{"slug": "kotc-reg-test", "accept_terms": true, "accept_liability": true, "team_name": "Lions"}')$q$, tests.uid('cap.lions@kotc.test')),
                             'registration closed', 'fechadas');
  update public.tournaments set settings = jsonb_set(settings, '{registration,open}', 'true') where slug = 'kotc-reg-test';

  perform tests.expect_error(format($q$select public.register_team_service(%L, '{"slug": "kotc-reg-test", "accept_terms": true, "accept_liability": true, "team_name": "Lions", "captain_name": "Cap", "players": [{"name": "Aa", "jersey": 9}, {"name": "Bb", "jersey": 9}]}')$q$,
                             tests.uid('cap.lions@kotc.test')), 'duplicate jersey', 'repetido');
  perform tests.expect_error(format($q$select public.register_team_service(%L, '{"slug": "kotc-reg-test", "accept_terms": true, "accept_liability": true, "team_name": "Lions", "captain_name": "Cap", "players": [{"name":"P1"},{"name":"P2"},{"name":"P3"},{"name":"P4"},{"name":"P5"},{"name":"P6"}]}')$q$,
                             tests.uid('cap.lions@kotc.test')), 'roster limit', 'limite');

  v_res := public.register_team_service(tests.uid('cap.lions@kotc.test'), jsonb_build_object(
    'slug', 'kotc-reg-test', 'accept_terms', true, 'accept_liability', true, 'ip', '203.0.113.7', 'user_agent', 'Test Browser', 'team_name', 'Framingham Lions', 'short_name', 'fl!', 'captain_name', 'Cap Lions', 'phone', '508-000-0000',
    'email', 'cap.lions@kotc.test', 'captain_plays', true, 'captain_jersey', 10,
    'players', jsonb_build_array(jsonb_build_object('name', 'Player Nine', 'jersey', 9), jsonb_build_object('name', 'Player Seven', 'jersey', 7, 'email', 'p7@kotc.test'))));
  perform tests.assert((select status from public.teams where id = (v_res ->> 'team_id')::uuid) = 'pending', 'team pending after registration');
  perform tests.assert((select short_name from public.teams where id = (v_res ->> 'team_id')::uuid) = 'FL', 'short name sanitized');
  perform tests.assert((select count(*) from public.team_rosters where team_id = (v_res ->> 'team_id')::uuid) = 3, 'captain + 2 players on roster');
  perform tests.assert((select role from public.profiles where email = 'cap.lions@kotc.test') = 'captain', 'account became captain');
  perform tests.assert((select status from public.tournaments where slug = 'kotc-reg-test') = 'registration', 'tournament moved to registration');
  perform tests.assert((select count(*) from public.rule_acceptances where team_id = (v_res ->> 'team_id')::uuid) = 1, 'acceptance recorded');
  perform tests.assert((select ip from public.rule_acceptances where team_id = (v_res ->> 'team_id')::uuid) = '203.0.113.7', 'ip recorded');
  perform tests.assert((select terms ->> 'walkover' from public.rule_acceptances where team_id = (v_res ->> 'team_id')::uuid) like '%5 minutos%', 'walkover rule in the accepted copy');
  perform tests.assert((select jsonb_array_length(terms -> 'tiebreakers') from public.rule_acceptances where team_id = (v_res ->> 'team_id')::uuid) = 7, 'tie-breakers in the accepted copy');
  perform tests.expect_error(format($q$select public.register_team_service(%L, '{"slug": "kotc-reg-test", "team_name": "No Terms", "captain_name": "Cap X"}')$q$, tests.uid('cap.late@kotc.test')),
                             'registration without accepting terms', 'aceitar');

  perform public.register_team_service(tests.uid('cap.eagles@kotc.test'), '{"slug": "kotc-reg-test", "accept_terms": true, "accept_liability": true, "team_name": "Eagles", "captain_name": "Cap Eagles"}');
  perform tests.expect_error(format($q$select public.register_team_service(%L, '{"slug": "kotc-reg-test", "accept_terms": true, "accept_liability": true, "team_name": "Late", "captain_name": "Late Cap"}')$q$,
                             tests.uid('cap.late@kotc.test')), 'no spots left', 'vagas');
end $$;
reset role;

-- public does not see pending teams
select set_config('request.jwt.claims', '', false) \gset ignored_
set role anon;
do $$ begin
  perform tests.assert(not exists (select 1 from public.teams where name = 'Framingham Lions'), 'pending team hidden from public');
end $$;
reset role;

-- captain: sees own team, edits crest, submits payment
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('cap.lions@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
do $$
declare v_team uuid := (select id from public.teams where name = 'Framingham Lions'); v_s jsonb;
begin
  perform tests.assert(v_team is not null, 'captain sees own pending team');
  perform public.update_my_team(v_team, null, null, 'https://cdn/crest.png');
  perform tests.assert((select logo_url from public.teams where id = v_team) = 'https://cdn/crest.png', 'crest set');
  perform tests.expect_error(format('select public.submit_payment(%L, 250)', v_team), 'payment without receipt', 'comprovante');
  perform tests.expect_error(format($q$select public.submit_payment(%L, 250, 'other-team/x.png')$q$, v_team), 'receipt of another folder', 'inválido');
  perform public.submit_payment(v_team, 200, v_team || '/receipt.png');
  v_s := public.get_team_payment_summary(v_team);
  perform tests.assert((v_s ->> 'min_deposit')::numeric = 250 and (v_s ->> 'pending')::numeric = 200 and (v_s ->> 'confirmed')::numeric = 0, 'summary pending');
  perform tests.expect_error(format('select public.review_payment(%L, true)', (select id from public.team_payments limit 1)), 'captain approving own payment', 'administradores');
  perform tests.expect_error('insert into public.team_payments (tournament_id, team_id, amount) values (gen_random_uuid(), gen_random_uuid(), 1)', 'direct insert');
  perform tests.assert((select count(*) from public.teams where name = 'Eagles') = 0, 'captain does not see other pending teams');
end $$;
reset role;

-- admin reviews
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
do $$
declare v_team uuid := (select id from public.teams where name = 'Framingham Lions');
begin
  perform public.review_payment((select id from public.team_payments where team_id = v_team), true, 'ok');
  perform tests.assert((select status from public.teams where id = v_team) = 'pending', '200 < 25% (250): still pending');
  perform public.submit_payment(v_team, 100, null, 'cash', 'paid at the venue');      -- admin registers cash, auto-confirmed
  perform tests.assert((select status from public.teams where id = v_team) = 'registered', '300 >= 250: registered');
  perform public.submit_payment(v_team, 700, null, 'zelle');
  perform tests.assert((select status from public.teams where id = v_team) = 'confirmed', 'fully paid: confirmed');
  perform tests.assert(exists (select 1 from public.audit_logs where action = 'team.registered'), 'registration audited');
end $$;
reset role;

-- terms: public read, captain re-accepts, evidence is immutable, admin sees it
select set_config('request.jwt.claims', '', false) \gset ignored_
set role anon;
do $$ begin
  perform tests.assert(public.get_terms('kotc-reg-test') ->> 'conduct' like '%TOLERÂNCIA ZERO%', 'public can read the terms');
end $$;
reset role;
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('cap.eagles@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
do $$
declare v_team uuid := (select id from public.teams where name = 'Eagles');
begin
  perform public.accept_terms(v_team, 'Phone');
  perform tests.assert((select count(*) from public.rule_acceptances where team_id = v_team) = 2, 'captain can accept again');
  perform tests.expect_error(format('select public.accept_terms(%L)', (select team_id from public.team_captains tc join public.profiles p on p.id = tc.profile_id where p.email = 'cap.lions@kotc.test' limit 1)),
                             'accept for another team', 'capitão');
  perform tests.expect_error('update public.rule_acceptances set accepted_name = ''x''', 'editing acceptance', 'permission denied');
end $$;
reset role;
