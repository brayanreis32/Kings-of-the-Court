-- Storage upload permissions (regression: "name" resolved to teams.name)
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
insert into public.tournaments (name, slug, edition, format, max_teams, is_published) values ('KOTC Storage', 'kotc-storage', 99, 'league', 4, true);
insert into public.teams (tournament_id, name, short_name) select id, 'Storage Team', 'STO' from public.tournaments where slug = 'kotc-storage';
do $$
declare v_t uuid := (select id from public.tournaments where slug = 'kotc-storage');
        v_team uuid := (select id from public.teams where name = 'Storage Team');
begin
  perform public.set_team_captain(v_team, tests.uid('captain2@kotc.test'));
  insert into storage.objects (bucket_id, name) values ('team-logos', v_team || '/crest-admin.png');
  insert into storage.objects (bucket_id, name) values ('tournament-logos', v_t || '/logo.png');
  insert into storage.objects (bucket_id, name) values ('tournament-banners', v_t || '/banner.jpg');
  insert into storage.objects (bucket_id, name) values ('documents', v_t || '/regulamento.pdf');
  insert into storage.objects (bucket_id, name) values ('payment-receipts', v_team || '/comprovante-admin.jpg');
  perform tests.expect_error(format($q$insert into storage.objects (bucket_id, name) values ('team-logos', '%s/x.png')$q$, gen_random_uuid()),
                             'crest for a team that does not exist', 'row-level security');
end $$;
reset role;

select set_config('request.jwt.claims', json_build_object('sub', tests.uid('captain2@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
do $$
declare v_team uuid := (select t.id from public.teams t join public.team_captains c on c.team_id = t.id where t.name = 'Storage Team');
begin
  insert into storage.objects (bucket_id, name) values ('team-logos', v_team || '/crest-captain.png');
  insert into storage.objects (bucket_id, name) values ('payment-receipts', v_team || '/comprovante.jpg');
  perform tests.expect_error(format($q$insert into storage.objects (bucket_id, name) values ('team-logos', '%s/x.png')$q$,
                             (select id from public.teams where name = 'Team 03' limit 1)), 'captain uploading another team crest', 'row-level security');
  perform tests.expect_error(format($q$insert into storage.objects (bucket_id, name) values ('documents', '%s/x.pdf')$q$,
                             (select tournament_id from public.teams where id = v_team)), 'captain uploading documents', 'row-level security');
end $$;
reset role;
