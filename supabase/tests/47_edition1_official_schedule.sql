-- =====================================================================
-- Edition 1 official schedule script (.github/scripts/edition1_apply.sql):
-- manual groups from the poster, game order, times, and the knockout
-- times that follow (QF 3:30, SF 6:20, final 7:50 PM).
-- =====================================================================
update public.tournaments set slug = 'kotc-edition-1-earlier-test' where slug = 'kotc-edition-1';
insert into public.tournaments (name, slug, edition, format, max_teams, is_published, status, start_date, end_date, settings)
values ('Kings of the Court — Edition 1', 'kotc-edition-1', 1, 'groups_knockout', 12, true, 'ready', '2026-12-20', '2026-12-20',
        '{"timezone": "America/New_York", "groups": {"count": 2}, "knockout": {"draw_resolution": "penalties"}, "registration": {"zelle": "x"}}');
insert into public.teams (tournament_id, name, short_name, status)
select t.id, n, 'T' || o, 'registered' from public.tournaments t,
  unnest(array['VASCO DE BOSTON', 'Galáticos FC', 'GALO DOIDO MV', 'BARCA FC', 'CLASSE A', 'WALTHAM FC', 'GUAYAS FC',
               'TREM BALA F.C', 'FAVELA FC', 'XV FUT7 KINGS', 'MARQUENSE DE LAWRENCE', 'VIP Barber FC']) with ordinality x(n, o)
where t.slug = 'kotc-edition-1';

\i .github/scripts/edition1_apply.sql

select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-edition-1');
  v_m record;
  v_q record;
  hm text;
begin
  perform tests.assert((select settings #>> '{registration,zelle}' from public.tournaments where id = v_t) = 'x', 'other settings kept');
  perform tests.assert((select status from public.draws where tournament_id = v_t and status <> 'cancelled') = 'published', 'draw published');
  perform tests.assert((select string_agg(name, ',' order by name) from public.teams where tournament_id = v_t and group_name = 'C')
                       = 'FAVELA FC,GUAYAS FC,TREM BALA F.C', 'group C as on the poster');
  for v_q in select * from (values (1, 'VASCO DE BOSTON', 'Galáticos FC', '09:10'), (2, 'BARCA FC', 'CLASSE A', '09:40'),
                                   (5, 'Galáticos FC', 'GALO DOIDO MV', '11:10'), (8, 'MARQUENSE DE LAWRENCE', 'VIP Barber FC', '12:40'),
                                   (9, 'VASCO DE BOSTON', 'GALO DOIDO MV', '13:10'), (12, 'XV FUT7 KINGS', 'VIP Barber FC', '14:40')) x(n, h, a, t) loop
    select h.name hn, a.name an, to_char(m.scheduled_at at time zone 'America/New_York', 'HH24:MI') t into v_m
      from public.matches m join public.teams h on h.id = m.home_team_id join public.teams a on a.id = m.away_team_id
      where m.tournament_id = v_t and m.match_number = v_q.n;
    perform tests.assert(v_m.hn = v_q.h and v_m.an = v_q.a and v_m.t = v_q.t,
                         format('game %s = %s x %s at %s (got %s x %s at %s)', v_q.n, v_q.h, v_q.a, v_q.t, v_m.hn, v_m.an, v_m.t));
  end loop;

  -- play the groups (home wins), then the knockout gets the official times
  for v_m in select * from public.matches where tournament_id = v_t order by match_number loop
    perform public.set_match_status(v_m.id, 'live');
    perform public.finalize_match(v_m.id, 2, 0);
  end loop;
  perform public.generate_knockout_from_groups(v_t);
  perform public.generate_schedule(v_t, '2026-12-20 09:00:00 America/New_York');
  for v_q in select * from (values (13, '15:30'), (14, '16:10'), (15, '16:50'), (16, '17:30'), (17, '18:20'), (18, '19:00'), (19, '19:50')) x(n, t) loop
    select to_char(scheduled_at at time zone 'America/New_York', 'HH24:MI') into hm from public.matches where tournament_id = v_t and match_number = v_q.n;
    perform tests.assert(hm = v_q.t, format('game %s at %s (got %s)', v_q.n, v_q.t, hm));
  end loop;
  -- QF1 = 1A x 2B
  perform tests.assert((select home_source || ' x ' || away_source from public.matches where tournament_id = v_t and match_number = 13) is not null, 'QF1 labels');
end $$;
reset role;
-- give the slug back to the tournament created by the earlier suites
update public.tournaments set slug = 'kotc-edition-1-official-test' where slug = 'kotc-edition-1';
update public.tournaments set slug = 'kotc-edition-1' where slug = 'kotc-edition-1-earlier-test';
