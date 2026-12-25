-- Quick result entry for a match that was already played: in one call the
-- administrator records goals (with assists), cards and the final score.
-- Works from scheduled, postponed, live or paused. Atomic: if anything is
-- wrong nothing is saved.
create or replace function public.record_match_result(
  p_match_id uuid, p_events jsonb default '[]'::jsonb,
  p_home_score int default null, p_away_score int default null,
  p_home_penalties int default null, p_away_penalties int default null,
  p_notes text default null)
returns public.matches language plpgsql security definer set search_path = '' as $$
declare
  v_m public.matches;
  e jsonb;
begin
  perform private.require(private.is_admin(), 'Only administrators can record a past result');
  select * into v_m from public.matches where id = p_match_id for update;
  if not found then raise exception 'Match not found'; end if;
  if v_m.status not in ('scheduled', 'postponed', 'live', 'paused') then
    raise exception 'This match is already %; reopen it first', v_m.status;
  end if;
  if v_m.home_team_id is null or v_m.away_team_id is null then raise exception 'Both teams must be defined'; end if;
  if jsonb_typeof(coalesce(p_events, '[]')) <> 'array' then raise exception 'Invalid events'; end if;

  if v_m.status in ('scheduled', 'postponed') then
    perform private.begin_trusted('past result recorded');
    update public.matches set status = 'live', started_at = coalesce(started_at, scheduled_at, now()),
           home_score = coalesce(home_score, 0), away_score = coalesce(away_score, 0)
     where id = p_match_id;
    update public.tournaments set status = 'live' where id = v_m.tournament_id and status in ('ready', 'registration', 'draft');
    perform private.refresh_round_status(v_m.round_id);
    perform private.end_trusted();
  end if;

  for e in select * from jsonb_array_elements(coalesce(p_events, '[]')) loop
    perform public.add_match_event(p_match_id, (e ->> 'team_id')::uuid, e ->> 'type',
      nullif(e ->> 'player_id', '')::uuid, nullif(e ->> 'minute', '')::int, nullif(e ->> 'description', ''),
      nullif(e ->> 'assist_player_id', '')::uuid);
  end loop;

  return public.finalize_match(p_match_id, p_home_score, p_away_score, p_home_penalties, p_away_penalties,
                               null, null, p_notes);
end $$;
revoke execute on function public.record_match_result(uuid, jsonb, int, int, int, int, text) from public, anon;
grant execute on function public.record_match_result(uuid, jsonb, int, int, int, int, text) to authenticated, service_role;
