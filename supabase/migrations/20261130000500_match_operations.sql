-- =====================================================================
-- KINGS OF THE COURT — 0500 MATCH OPERATIONS
-- Status flow, live score, events, finalization (standings + bracket
-- advance + champion), reopening with authorization and reason.
-- =====================================================================

-- Goals credited to each side from events (own goals count for the opponent).
create or replace function private.event_goal_counts(p_match_id uuid, out o_home int, out o_away int)
language sql stable as $$
  select
    count(*) filter (where (e.team_id = m.home_team_id and e.event_type in ('goal', 'penalty_goal'))
                        or (e.team_id = m.away_team_id and e.event_type = 'own_goal'))::int,
    count(*) filter (where (e.team_id = m.away_team_id and e.event_type in ('goal', 'penalty_goal'))
                        or (e.team_id = m.home_team_id and e.event_type = 'own_goal'))::int
  from public.matches m left join public.match_events e on e.match_id = m.id
  where m.id = p_match_id
$$;

create or replace function private.refresh_round_status(p_round_id uuid)
returns void language plpgsql as $$
begin
  if p_round_id is null then return; end if;
  update public.tournament_rounds r set status = case
      when not exists (select 1 from public.matches m where m.round_id = r.id and m.status not in ('completed', 'cancelled'))
        then 'completed'
      when exists (select 1 from public.matches m where m.round_id = r.id and m.status in ('live', 'paused', 'completed'))
        then 'in_progress'
      else 'pending' end
  where r.id = p_round_id;
end $$;

-- Champion / runner-up / top scorer once the competition is decided.
create or replace function private.refresh_tournament_outcome(p_tournament_id uuid)
returns void language plpgsql as $$
declare
  v_t public.tournaments;
  v_final public.matches;
  v_champion uuid; v_runner uuid;
  v_pending int;
  v_scorer record;
begin
  select * into v_t from public.tournaments where id = p_tournament_id;
  select count(*) into v_pending from public.matches
   where tournament_id = p_tournament_id and status not in ('completed', 'cancelled');

  if v_t.format in ('knockout', 'groups_knockout') then
    select m.* into v_final from public.matches m join public.tournament_rounds r on r.id = m.round_id
     where m.tournament_id = p_tournament_id and r.stage_type = 'final' and m.status = 'completed'
     order by r.round_order desc limit 1;
    if found then
      v_champion := v_final.winner_team_id;
      v_runner := case when v_final.winner_team_id = v_final.home_team_id then v_final.away_team_id else v_final.home_team_id end;
    end if;
  elsif v_t.format = 'league' and v_pending = 0 then
    select team_id into v_champion from public.standings where tournament_id = p_tournament_id and position = 1;
    select team_id into v_runner from public.standings where tournament_id = p_tournament_id and position = 2;
  end if;

  update public.tournaments set champion_team_id = v_champion,
         status = case when v_champion is not null and v_pending = 0 then 'completed'
                       when v_champion is null and status = 'completed' then 'live'
                       else status end
   where id = p_tournament_id;

  delete from public.tournament_awards where tournament_id = p_tournament_id and award_type in ('champion', 'runner_up', 'top_scorer');
  if v_champion is not null then
    insert into public.tournament_awards (tournament_id, award_type, team_id) values (p_tournament_id, 'champion', v_champion);
    if v_runner is not null then
      insert into public.tournament_awards (tournament_id, award_type, team_id) values (p_tournament_id, 'runner_up', v_runner);
    end if;
    if v_pending = 0 then
      select e.player_id, e.team_id, count(*) as goals into v_scorer
        from public.match_events e join public.matches m on m.id = e.match_id
       where e.tournament_id = p_tournament_id and e.player_id is not null and m.status = 'completed'
         and e.event_type in ('goal', 'penalty_goal')
       group by e.player_id, e.team_id order by count(*) desc, min(e.created_at) limit 1;
      if found then
        insert into public.tournament_awards (tournament_id, award_type, player_id, team_id, value)
        values (p_tournament_id, 'top_scorer', v_scorer.player_id, v_scorer.team_id, v_scorer.goals);
      end if;
    end if;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- STATUS
-- ---------------------------------------------------------------------
create or replace function public.set_match_status(p_match_id uuid, p_status text, p_reason text default null)
returns public.matches language plpgsql security definer set search_path = '' as $$
declare v_m public.matches; v_ok boolean;
begin
  perform private.require(private.has_permission('match_status'), 'You cannot change match status');
  select * into v_m from public.matches where id = p_match_id for update;
  if not found then raise exception 'Match not found'; end if;
  if p_status = 'completed' then raise exception 'Use finalize_match to complete a match'; end if;

  v_ok := case
    when v_m.status = 'scheduled' and p_status in ('live', 'postponed') then true
    when v_m.status = 'live' and p_status in ('paused') then true
    when v_m.status = 'paused' and p_status in ('live') then true
    when v_m.status = 'postponed' and p_status in ('scheduled') then true
    when p_status = 'cancelled' and v_m.status <> 'completed' then private.is_admin()
    else false end;
  if not v_ok then
    raise exception 'Invalid status change % -> % (or not allowed for your role)', v_m.status, p_status;
  end if;
  if p_status = 'live' and (v_m.home_team_id is null or v_m.away_team_id is null) then
    raise exception 'Both teams must be defined before kick-off';
  end if;
  if p_status in ('cancelled', 'postponed') and length(trim(coalesce(p_reason, ''))) < 5 then
    raise exception 'A reason is required to postpone or cancel a match';
  end if;

  perform private.begin_trusted(p_reason);
  update public.matches set status = p_status,
         started_at = case when p_status = 'live' and started_at is null then now() else started_at end,
         home_score = case when p_status = 'live' then coalesce(home_score, 0) else home_score end,
         away_score = case when p_status = 'live' then coalesce(away_score, 0) else away_score end
   where id = p_match_id returning * into v_m;
  update public.tournaments set status = 'live' where id = v_m.tournament_id and status in ('ready', 'registration', 'draft')
     and p_status = 'live';
  perform private.refresh_round_status(v_m.round_id);
  perform private.end_trusted();
  return v_m;
end $$;

-- ---------------------------------------------------------------------
-- LIVE SCORE
-- ---------------------------------------------------------------------
create or replace function public.update_match_score(p_match_id uuid, p_home_score int, p_away_score int)
returns public.matches language plpgsql security definer set search_path = '' as $$
declare v_m public.matches; v_g record;
begin
  perform private.require(private.has_permission('match_score'), 'You cannot change scores');
  select * into v_m from public.matches where id = p_match_id for update;
  if not found then raise exception 'Match not found'; end if;
  if v_m.status not in ('live', 'paused') then raise exception 'Scores can only be edited while the match is live or paused'; end if;
  if p_home_score < 0 or p_away_score < 0 then raise exception 'Scores cannot be negative'; end if;
  select * into v_g from private.event_goal_counts(p_match_id);
  if p_home_score < v_g.o_home or p_away_score < v_g.o_away then
    raise exception 'Score is lower than the goals already registered (% x %). Remove events first.', v_g.o_home, v_g.o_away;
  end if;
  perform private.begin_trusted();
  update public.matches set home_score = p_home_score, away_score = p_away_score where id = p_match_id returning * into v_m;
  perform private.end_trusted();
  return v_m;
end $$;

-- ---------------------------------------------------------------------
-- EVENTS
-- ---------------------------------------------------------------------
create or replace function public.add_match_event(
  p_match_id uuid, p_team_id uuid, p_event_type text, p_player_id uuid default null,
  p_minute int default null, p_description text default null)
returns public.match_events language plpgsql security definer set search_path = '' as $$
declare
  v_m public.matches;
  v_e public.match_events;
  v_auto boolean;
  v_home_delta int := 0; v_away_delta int := 0;
begin
  perform private.require(private.has_permission('match_events'), 'You cannot register match events');
  select * into v_m from public.matches where id = p_match_id for update;
  if not found then raise exception 'Match not found'; end if;
  if v_m.status not in ('live', 'paused') then
    raise exception 'Events can only be registered while the match is live or paused (status: %)', v_m.status;
  end if;

  insert into public.match_events (match_id, tournament_id, team_id, player_id, event_type, minute, description, created_by)
  values (p_match_id, v_m.tournament_id, p_team_id, p_player_id, p_event_type, p_minute, p_description, auth.uid())
  returning * into v_e;

  select coalesce((settings ->> 'auto_score_from_events')::boolean, true) into v_auto
    from public.tournaments where id = v_m.tournament_id;
  if v_auto then
    if p_event_type in ('goal', 'penalty_goal') then
      if p_team_id = v_m.home_team_id then v_home_delta := 1; else v_away_delta := 1; end if;
    elsif p_event_type = 'own_goal' then
      if p_team_id = v_m.home_team_id then v_away_delta := 1; else v_home_delta := 1; end if;
    end if;
    if v_home_delta + v_away_delta > 0 then
      perform private.begin_trusted();
      update public.matches set home_score = coalesce(home_score, 0) + v_home_delta,
                                away_score = coalesce(away_score, 0) + v_away_delta
       where id = p_match_id;
      perform private.end_trusted();
    end if;
  end if;
  return v_e;
end $$;

create or replace function public.remove_match_event(p_event_id uuid, p_reason text default null)
returns public.matches language plpgsql security definer set search_path = '' as $$
declare
  v_e public.match_events;
  v_m public.matches;
  v_auto boolean;
begin
  perform private.require(private.has_permission('match_events'), 'You cannot remove match events');
  select * into v_e from public.match_events where id = p_event_id;
  if not found then raise exception 'Event not found'; end if;
  select * into v_m from public.matches where id = v_e.match_id for update;
  if v_m.status not in ('live', 'paused') then
    raise exception 'Events of a match that is not live/paused cannot be removed (reopen it first)';
  end if;
  perform private.begin_trusted(p_reason);
  delete from public.match_events where id = p_event_id;
  select coalesce((settings ->> 'auto_score_from_events')::boolean, true) into v_auto
    from public.tournaments where id = v_m.tournament_id;
  if v_auto and v_e.event_type in ('goal', 'penalty_goal', 'own_goal') then
    update public.matches set
      home_score = greatest(coalesce(home_score, 0) - case when (v_e.event_type <> 'own_goal') = (v_e.team_id = home_team_id) then 1 else 0 end, 0),
      away_score = greatest(coalesce(away_score, 0) - case when (v_e.event_type <> 'own_goal') = (v_e.team_id = away_team_id) then 1 else 0 end, 0)
     where id = v_m.id returning * into v_m;
  end if;
  perform private.end_trusted();
  return v_m;
end $$;

-- ---------------------------------------------------------------------
-- FINALIZE
-- 1 validate score  2 validate events  3-4 save + finalize
-- 5 standings  6-8 stats/scorers/cards are derived views (always current)
-- 9 advance winner (and loser to 3rd place)  10-12 realtime broadcast via
-- table changes  13 audit
-- ---------------------------------------------------------------------
create or replace function public.finalize_match(
  p_match_id uuid,
  p_home_score int default null, p_away_score int default null,
  p_home_penalties int default null, p_away_penalties int default null,
  p_decided_by text default null, p_winner_team_id uuid default null,
  p_notes text default null)
returns public.matches language plpgsql security definer set search_path = '' as $$
declare
  v_m public.matches;
  v_old jsonb;
  v_t public.tournaments;
  v_home int; v_away int;
  v_g record;
  v_strict boolean;
  v_winner uuid;
  v_loser uuid;
  v_decided text;
  v_next public.matches;
begin
  perform private.require(private.has_permission('match_finalize'), 'You cannot finalize matches');
  select * into v_m from public.matches where id = p_match_id for update;
  if not found then raise exception 'Match not found'; end if;
  v_old := to_jsonb(v_m);
  if v_m.status not in ('scheduled', 'live', 'paused') then
    raise exception 'Match cannot be finalized from status %', v_m.status;
  end if;
  if v_m.home_team_id is null or v_m.away_team_id is null then raise exception 'Both teams must be defined'; end if;
  select * into v_t from public.tournaments where id = v_m.tournament_id for update;

  -- walkover
  if p_decided_by = 'walkover' then
    if p_winner_team_id is null or p_winner_team_id not in (v_m.home_team_id, v_m.away_team_id) then
      raise exception 'Walkover requires the winning team';
    end if;
    v_home := case when p_winner_team_id = v_m.home_team_id then private.setting_int(v_t.settings, '{walkover,score_for}', 3)
                   else private.setting_int(v_t.settings, '{walkover,score_against}', 0) end;
    v_away := case when p_winner_team_id = v_m.away_team_id then private.setting_int(v_t.settings, '{walkover,score_for}', 3)
                   else private.setting_int(v_t.settings, '{walkover,score_against}', 0) end;
    v_winner := p_winner_team_id;
    v_decided := 'walkover';
  else
    v_home := coalesce(p_home_score, v_m.home_score);
    v_away := coalesce(p_away_score, v_m.away_score);
    -- 1. score
    if v_home is null or v_away is null then raise exception 'Final score is required'; end if;
    if v_home < 0 or v_away < 0 then raise exception 'Scores cannot be negative'; end if;
    -- 2. events
    select * into v_g from private.event_goal_counts(p_match_id);
    v_strict := coalesce((v_t.settings ->> 'strict_goal_events')::boolean, false);
    if v_home < v_g.o_home or v_away < v_g.o_away then
      raise exception 'Score (% x %) is lower than registered goals (% x %)', v_home, v_away, v_g.o_home, v_g.o_away;
    end if;
    if v_strict and (v_home <> v_g.o_home or v_away <> v_g.o_away) then
      raise exception 'Every goal must have a registered event (registered % x %, score % x %)', v_g.o_home, v_g.o_away, v_home, v_away;
    end if;

    if v_home > v_away then v_winner := v_m.home_team_id; v_decided := 'regular';
    elsif v_away > v_home then v_winner := v_m.away_team_id; v_decided := 'regular';
    elsif v_m.stage = 'knockout' then
      if p_decided_by = 'draw_lot' then
        if p_winner_team_id is null or p_winner_team_id not in (v_m.home_team_id, v_m.away_team_id) then
          raise exception 'Draw lot requires the winning team';
        end if;
        v_winner := p_winner_team_id; v_decided := 'draw_lot';
      else
        if p_home_penalties is null or p_away_penalties is null or p_home_penalties = p_away_penalties then
          raise exception 'Knockout match tied %-%: register the penalty shoot-out (or a draw lot) to decide the winner', v_home, v_away;
        end if;
        v_winner := case when p_home_penalties > p_away_penalties then v_m.home_team_id else v_m.away_team_id end;
        v_decided := 'penalties';
      end if;
    else
      v_winner := null; v_decided := 'regular';
    end if;
  end if;
  v_loser := case when v_winner = v_m.home_team_id then v_m.away_team_id when v_winner = v_m.away_team_id then v_m.home_team_id end;

  perform private.begin_trusted('match finalized');
  -- 3/4. save + finalize
  update public.matches set
    home_score = v_home, away_score = v_away,
    home_penalties = case when v_decided = 'penalties' then p_home_penalties end,
    away_penalties = case when v_decided = 'penalties' then p_away_penalties end,
    winner_team_id = v_winner, decided_by = v_decided, status = 'completed',
    started_at = coalesce(started_at, now()), finalized_at = now(), finalized_by = auth.uid(),
    notes = coalesce(p_notes, notes)
  where id = p_match_id returning * into v_m;

  -- 9. bracket advance
  if v_m.next_match_id is not null and v_winner is not null then
    select * into v_next from public.matches where id = v_m.next_match_id for update;
    if v_next.status <> 'scheduled' then raise exception 'Next match already started; cannot advance'; end if;
    if v_m.next_match_slot = 'home' then
      update public.matches set home_team_id = v_winner where id = v_next.id;
    else
      update public.matches set away_team_id = v_winner where id = v_next.id;
    end if;
  end if;
  if v_m.loser_next_match_id is not null and v_loser is not null then
    if v_m.loser_next_match_slot = 'home' then
      update public.matches set home_team_id = v_loser where id = v_m.loser_next_match_id and status = 'scheduled';
    else
      update public.matches set away_team_id = v_loser where id = v_m.loser_next_match_id and status = 'scheduled';
    end if;
  end if;

  -- 5. standings (league/group, or general table for pure knockout)
  perform private.recalculate_standings(v_m.tournament_id);
  perform private.refresh_round_status(v_m.round_id);
  if v_t.status in ('ready', 'registration', 'draft') then
    update public.tournaments set status = 'live' where id = v_t.id;
  end if;
  perform private.refresh_tournament_outcome(v_m.tournament_id);
  -- 13. audit
  perform private.log_audit('match.finalized', 'match', v_m.id, v_m.tournament_id, v_old, to_jsonb(v_m));
  perform private.end_trusted();
  return v_m;
end $$;

-- ---------------------------------------------------------------------
-- REOPEN (admin, mandatory reason). Downstream bracket slots are cleared;
-- if the next match was already played it must be reopened first.
-- ---------------------------------------------------------------------
create or replace function public.reopen_match(p_match_id uuid, p_reason text)
returns public.matches language plpgsql security definer set search_path = '' as $$
declare
  v_m public.matches;
  v_old jsonb;
  v_loser uuid;
begin
  perform private.require(private.has_permission('match_reopen'), 'Only administrators can reopen finalized matches');
  perform private.require(length(trim(coalesce(p_reason, ''))) >= 5, 'A reason (min. 5 characters) is required');
  select * into v_m from public.matches where id = p_match_id for update;
  if not found then raise exception 'Match not found'; end if;
  if v_m.status <> 'completed' then raise exception 'Only finalized matches can be reopened'; end if;
  v_old := to_jsonb(v_m);
  v_loser := case when v_m.winner_team_id = v_m.home_team_id then v_m.away_team_id
                  when v_m.winner_team_id = v_m.away_team_id then v_m.home_team_id end;

  if exists (select 1 from public.matches n where n.id in (v_m.next_match_id, v_m.loser_next_match_id)
             and n.status not in ('scheduled', 'postponed', 'cancelled')) then
    raise exception 'The following bracket match has already started. Reopen it first.';
  end if;

  perform private.begin_trusted(p_reason);
  if v_m.next_match_id is not null then
    update public.matches set
      home_team_id = case when v_m.next_match_slot = 'home' and home_team_id = v_m.winner_team_id then null else home_team_id end,
      away_team_id = case when v_m.next_match_slot = 'away' and away_team_id = v_m.winner_team_id then null else away_team_id end
     where id = v_m.next_match_id;
  end if;
  if v_m.loser_next_match_id is not null then
    update public.matches set
      home_team_id = case when v_m.loser_next_match_slot = 'home' and home_team_id = v_loser then null else home_team_id end,
      away_team_id = case when v_m.loser_next_match_slot = 'away' and away_team_id = v_loser then null else away_team_id end
     where id = v_m.loser_next_match_id;
  end if;

  update public.matches set status = 'paused', winner_team_id = null, decided_by = null,
         home_penalties = null, away_penalties = null, finalized_at = null, finalized_by = null
   where id = p_match_id returning * into v_m;

  perform private.number_and_label_matches(v_m.tournament_id);
  perform private.recalculate_standings(v_m.tournament_id);
  perform private.refresh_round_status(v_m.round_id);
  perform private.refresh_tournament_outcome(v_m.tournament_id);
  update public.match_reopen_requests set status = 'approved', reviewed_by = auth.uid(), reviewed_at = now()
   where match_id = p_match_id and status = 'pending';
  perform private.log_audit('match.reopened', 'match', v_m.id, v_m.tournament_id, v_old, to_jsonb(v_m), p_reason);
  perform private.end_trusted();
  return v_m;
end $$;

-- Operators ask, admins decide.
create or replace function public.request_match_reopen(p_match_id uuid, p_reason text)
returns public.match_reopen_requests language plpgsql security definer set search_path = '' as $$
declare v_m public.matches; v_r public.match_reopen_requests;
begin
  perform private.require(private.has_permission('request_reopen'), 'You cannot request a reopen');
  select * into v_m from public.matches where id = p_match_id;
  if not found or v_m.status <> 'completed' then raise exception 'Only finalized matches can be reopened'; end if;
  insert into public.match_reopen_requests (match_id, tournament_id, reason, requested_by)
  values (p_match_id, v_m.tournament_id, trim(p_reason), auth.uid()) returning * into v_r;
  perform private.log_audit('match.reopen_requested', 'match', p_match_id, v_m.tournament_id, null, to_jsonb(v_r), p_reason);
  return v_r;
end $$;

create or replace function public.review_match_reopen(p_request_id uuid, p_approve boolean, p_notes text default null)
returns public.match_reopen_requests language plpgsql security definer set search_path = '' as $$
declare v_r public.match_reopen_requests;
begin
  perform private.require(private.is_admin(), 'Only administrators can review reopen requests');
  select * into v_r from public.match_reopen_requests where id = p_request_id for update;
  if not found or v_r.status <> 'pending' then raise exception 'Request not found or already reviewed'; end if;
  if p_approve then
    perform public.reopen_match(v_r.match_id, v_r.reason || coalesce(' | ' || p_notes, ''));
  end if;
  update public.match_reopen_requests set status = case when p_approve then 'approved' else 'rejected' end,
         reviewed_by = auth.uid(), reviewed_at = now(), review_notes = p_notes
   where id = p_request_id returning * into v_r;
  return v_r;
end $$;

-- Admin: manually set awards that are not automatic (best player, best goalkeeper...).
create or replace function public.set_award(
  p_tournament_id uuid, p_award_type text, p_player_id uuid default null, p_team_id uuid default null, p_notes text default null)
returns public.tournament_awards language plpgsql security definer set search_path = '' as $$
declare v_a public.tournament_awards;
begin
  perform private.require(private.is_admin(), 'Only administrators can set awards');
  insert into public.tournament_awards (tournament_id, award_type, player_id, team_id, notes)
  values (p_tournament_id, p_award_type, p_player_id,
          coalesce(p_team_id, (select r.team_id from public.team_rosters r
                               where r.player_id = p_player_id and r.tournament_id = p_tournament_id and r.status <> 'removed')),
          p_notes)
  on conflict (tournament_id, award_type) do update
    set player_id = excluded.player_id, team_id = excluded.team_id, notes = excluded.notes
  returning * into v_a;
  return v_a;
end $$;

revoke execute on function private.event_goal_counts(uuid), private.refresh_round_status(uuid),
  private.refresh_tournament_outcome(uuid) from public, anon, authenticated;
