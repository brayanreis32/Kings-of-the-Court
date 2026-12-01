-- Test helpers (local test cluster only)
create schema if not exists tests;
grant usage on schema tests to anon, authenticated, service_role;

create or replace function tests.assert(p_cond boolean, p_msg text) returns void language plpgsql as $$
begin
  if not coalesce(p_cond, false) then raise exception 'ASSERTION FAILED: %', p_msg; end if;
end $$;

-- Executes p_sql and requires it to fail (optionally with a message fragment).
create or replace function tests.expect_error(p_sql text, p_msg text, p_fragment text default null) returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if p_fragment is not null and position(lower(p_fragment) in lower(sqlerrm)) = 0 then
      raise exception 'EXPECTED ERROR containing "%" for [%] but got: %', p_fragment, p_msg, sqlerrm;
    end if;
    raise notice 'ok (blocked): % -> %', p_msg, sqlerrm;
    return;
  end;
  raise exception 'EXPECTED FAILURE but statement succeeded: %', p_msg;
end $$;

create or replace function tests.uid(p_email text) returns uuid language sql stable security definer as $$
  select id from auth.users where email = p_email
$$;

create or replace function tests.team(p_tournament uuid, p_name text) returns uuid language sql stable security definer as $$
  select id from public.teams where tournament_id = p_tournament and name = p_name
$$;

-- Play a match between two teams (identified by name) as the current user.
create or replace function tests.play(p_tournament uuid, p_x text, p_y text, p_gx int, p_gy int,
                                      p_pen_x int default null, p_pen_y int default null)
returns public.matches language plpgsql as $$
declare v_m public.matches; v_x uuid := tests.team(p_tournament, p_x); v_y uuid := tests.team(p_tournament, p_y);
begin
  select * into v_m from public.matches where tournament_id = p_tournament
    and ((home_team_id = v_x and away_team_id = v_y) or (home_team_id = v_y and away_team_id = v_x))
    and status <> 'completed' limit 1;
  if not found then raise exception 'No open match % x %', p_x, p_y; end if;
  perform public.set_match_status(v_m.id, 'live');
  if v_m.home_team_id = v_x then
    return public.finalize_match(v_m.id, p_gx, p_gy, p_pen_x, p_pen_y);
  else
    return public.finalize_match(v_m.id, p_gy, p_gx, p_pen_y, p_pen_x);
  end if;
end $$;

grant execute on all functions in schema tests to anon, authenticated, service_role;

-- Users (auth.users inserts fire the profile trigger)
insert into auth.users (email, raw_user_meta_data, last_sign_in_at) values
  ('admin@kotc.test',    '{"full_name": "Admin"}', now()),
  ('operator@kotc.test', '{"full_name": "Operator"}', now()),
  ('captain1@kotc.test', '{"full_name": "Captain One", "role": "admin"}', now()),   -- metadata role must be ignored
  ('captain2@kotc.test', '{"full_name": "Captain Two"}', now()),
  ('player1@kotc.test',  '{"full_name": "Player One"}', now()),
  ('outsider@kotc.test', '{"full_name": "Outsider"}', now());

-- First admin is bootstrapped from the SQL editor (backend context).
update public.profiles set role = 'admin' where email = 'admin@kotc.test';

do $$ begin
  perform tests.assert((select count(*) from public.profiles) = 6, 'profiles created by trigger');
  perform tests.assert((select role from public.profiles where email = 'captain1@kotc.test') = 'player',
                       'role from user metadata is ignored');
end $$;
