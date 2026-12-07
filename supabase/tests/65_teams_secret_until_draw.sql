-- Teams stay secret until the draw is published
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
insert into public.tournaments (name, slug, edition, format, max_teams, is_published, status, settings)
values ('KOTC Secret', 'kotc-secret', 98, 'groups_knockout', 4, true, 'registration', '{"groups": {"count": 2, "qualifiers_per_group": 2}}');
insert into public.teams (tournament_id, name, short_name) select id, x.n, x.s from public.tournaments,
  (values ('Secret A', 'SA'), ('Secret B', 'SB'), ('Secret C', 'SC'), ('Secret D', 'SD')) x(n, s) where slug = 'kotc-secret';
do $$
declare v_t uuid := (select id from public.tournaments where slug = 'kotc-secret');
begin
  perform public.set_team_captain(tests.team(v_t, 'Secret A'), tests.uid('captain2@kotc.test'));
  perform public.add_participant(tests.team(v_t, 'Secret B'), 'Hidden Player', null, 9);
end $$;
reset role;

-- before any draw
select set_config('request.jwt.claims', '', false) \gset ignored_
set role anon;
do $$ begin
  perform tests.assert((select count(*) from public.teams t join public.tournaments x on x.id = t.tournament_id where x.slug = 'kotc-secret') = 0, 'public sees no teams before the draw');
  perform tests.assert(not (public.get_registration_info('kotc-secret') ? 'teams_registered'), 'registration info has no team count');
  perform tests.assert(public.get_registration_info('kotc-secret') -> 'max_players' = 'null'::jsonb, 'no roster limit when none is configured');
  perform tests.assert((public.get_registration_info('kotc-secret') ->> 'spots_available')::boolean = false, 'full: no spots, without revealing the number');
  perform tests.assert(not exists (select 1 from public.players where full_name = 'Hidden Player'), 'public cannot see rostered players');
end $$;
reset role;

select set_config('request.jwt.claims', json_build_object('sub', tests.uid('captain2@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
do $$ begin
  perform tests.assert((select array_agg(t.name) from public.teams t join public.tournaments x on x.id = t.tournament_id where x.slug = 'kotc-secret') = array['Secret A'],
                       'captain sees only own team before the draw');
  perform tests.assert(not exists (select 1 from public.team_rosters r join public.teams t on t.id = r.team_id where t.name = 'Secret B'), 'captain cannot see other rosters');
end $$;
reset role;

-- draw confirmed but not yet published: still secret
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
do $$ begin
  perform public.confirm_draw((public.perform_draw((select id from public.tournaments where slug = 'kotc-secret'))).id);
end $$;
reset role;
select set_config('request.jwt.claims', '', false) \gset ignored_
set role anon;
do $$ begin
  perform tests.assert((select count(*) from public.matches m join public.tournaments x on x.id = m.tournament_id where x.slug = 'kotc-secret') = 0, 'matches hidden before publication');
  perform tests.assert((select count(*) from public.standings s join public.tournaments x on x.id = s.tournament_id where x.slug = 'kotc-secret') = 0, 'standings hidden before publication');
end $$;
reset role;

-- published: everything visible
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
do $$ begin
  perform public.publish_draw((select d.id from public.draws d join public.tournaments x on x.id = d.tournament_id where x.slug = 'kotc-secret'));
end $$;
reset role;
select set_config('request.jwt.claims', '', false) \gset ignored_
set role anon;
do $$ begin
  perform tests.assert((select count(*) from public.teams t join public.tournaments x on x.id = t.tournament_id where x.slug = 'kotc-secret') = 4, 'all teams visible after the draw');
  perform tests.assert((select count(*) from public.matches m join public.tournaments x on x.id = m.tournament_id where x.slug = 'kotc-secret') = 2, 'matches visible after the draw');
  perform tests.assert(exists (select 1 from public.players where full_name = 'Hidden Player'), 'rosters visible after the draw');
end $$;
reset role;
