-- Dry run as the administrator on Edition 1, game 2: start, goal, card,
-- finalize. Always rolls back (raises at the end) and reports each step.
do $$
declare
  v_t uuid := (select id from public.tournaments where slug = 'kotc-edition-1');
  v_admin uuid := (select id from public.profiles where role = 'admin' order by created_at limit 1);
  v_m public.matches;
  v_p uuid;
  v_log text := '';
begin
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  perform set_config('role', 'authenticated', true);
  select * into v_m from public.matches where tournament_id = v_t and match_number = 2;
  select player_id into v_p from public.team_rosters where team_id = v_m.home_team_id and status <> 'removed' limit 1;
  v_log := v_log || format('roster home=%s away=%s | ',
    (select count(*) from public.team_rosters where team_id = v_m.home_team_id and status <> 'removed'),
    (select count(*) from public.team_rosters where team_id = v_m.away_team_id and status <> 'removed'));
  begin perform public.set_match_status(v_m.id, 'live'); v_log := v_log || 'start ok | ';
  exception when others then v_log := v_log || 'start ERR: ' || sqlerrm || ' | '; end;
  begin perform public.add_match_event(v_m.id, v_m.home_team_id, 'goal', v_p, 5, null, null); v_log := v_log || 'goal ok | ';
  exception when others then v_log := v_log || 'goal ERR: ' || sqlerrm || ' | '; end;
  begin perform public.add_match_event(v_m.id, v_m.home_team_id, 'yellow_card', v_p, 6, null, null); v_log := v_log || 'card ok | ';
  exception when others then v_log := v_log || 'card ERR: ' || sqlerrm || ' | '; end;
  begin perform public.finalize_match(v_m.id, 1, 0); v_log := v_log || 'finalize ok';
  exception when others then v_log := v_log || 'finalize ERR: ' || sqlerrm; end;
  raise exception 'DRYRUN (rolled back): %', v_log;
end $$;
