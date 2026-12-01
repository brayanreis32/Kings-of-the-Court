-- Admin deletion tools (runs last: removes data created by earlier suites)
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('admin@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
do $$
declare
  v_ko uuid := (select id from public.tournaments where slug = 'kotc-edition-1');      -- completed, official published draw
  v_reg uuid := (select id from public.tournaments where slug = 'kotc-reg-test');
  v_lions uuid := (select id from public.teams where name = 'Framingham Lions');
  v_r jsonb;
begin
  perform tests.expect_error(format($q$select public.delete_tournament(%L, '')$q$, v_ko), 'delete without reason', 'motivo');

  -- reset keeps teams, removes the competition
  v_r := public.reset_competition(v_ko, 'Recomeçar os testes');
  perform tests.assert((select count(*) from public.matches where tournament_id = v_ko) = 0, 'matches removed');
  perform tests.assert((select count(*) from public.draws where tournament_id = v_ko) = 0, 'official draw removed');
  perform tests.assert((select count(*) from public.teams where tournament_id = v_ko) = 10, 'teams kept');
  perform tests.assert((select status from public.tournaments where id = v_ko) = 'registration', 'back to registration');
  perform public.confirm_draw((public.perform_draw(v_ko)).id);                         -- can draw again
  perform tests.assert((select count(*) from public.matches where tournament_id = v_ko) = 9, 'new draw works after reset');

  -- payments and teams
  perform public.delete_payment((select id from public.team_payments where team_id = v_lions and amount = 700), 'Pagamento de teste');
  perform tests.assert((select status from public.teams where id = v_lions) = 'registered', 'status recomputed after deleting payment');
  v_r := public.delete_team(v_lions, 'Time de teste');
  perform tests.assert(not exists (select 1 from public.teams where id = v_lions), 'team deleted');
  perform tests.assert(not exists (select 1 from public.players where full_name = 'Player Nine'), 'orphan players removed');
  perform tests.assert(exists (select 1 from public.players where full_name = 'Cap Lions'), 'player with account kept');

  -- user accounts
  perform tests.expect_error(format($q$select public.delete_user_account(%L, 'eu mesmo')$q$, auth.uid()), 'delete self', 'própria');
  perform public.delete_user_account(tests.uid('cap.lions@kotc.test'), 'Conta de teste');
  perform tests.assert(tests.uid('cap.lions@kotc.test') is null, 'auth user deleted');
  perform tests.assert((select profile_id from public.players where full_name = 'Cap Lions') is null, 'player history kept without account');

  -- whole tournaments
  v_r := public.delete_tournament(v_ko, 'Edição de teste');
  perform tests.assert(not exists (select 1 from public.tournaments where id = v_ko), 'tournament deleted');
  perform tests.assert(exists (select 1 from public.audit_logs where action = 'tournament.deleted' and reason = 'Edição de teste'), 'deletion audited');
  perform tests.expect_error('delete from public.audit_logs', 'audit still protected');
  perform public.delete_tournament(v_reg, 'Inscrições de teste');
end $$;
reset role;

-- non-admins cannot delete
select set_config('request.jwt.claims', json_build_object('sub', tests.uid('operator@kotc.test'), 'role', 'authenticated')::text, false) \gset ignored_
set role authenticated;
do $$ begin
  perform tests.expect_error(format($q$select public.delete_tournament(%L, 'tentativa do operador')$q$,
                             (select id from public.tournaments limit 1)), 'operator deleting tournament', 'administradores');
  perform tests.expect_error(format($q$select public.reset_competition(%L, 'tentativa do operador')$q$,
                             (select id from public.tournaments limit 1)), 'operator resetting', 'administradores');
end $$;
reset role;
