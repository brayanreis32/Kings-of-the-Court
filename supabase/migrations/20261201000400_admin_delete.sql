-- =====================================================================
-- KINGS OF THE COURT — 1100 ADMIN DELETION TOOLS (testing & cleanup)
-- Deleting is admin-only, always needs a reason and is written to the
-- audit log (audit rows themselves are never deleted; when the tournament
-- they point to is removed, their tournament_id becomes null).
-- =====================================================================

-- Audit rows stay immutable, except for the FK nulling that happens when the
-- referenced tournament/profile is deleted.
create or replace function private.audit_logs_immutable()
returns trigger language plpgsql as $$
begin
  if tg_op = 'UPDATE'
     and (to_jsonb(new) - 'tournament_id' - 'actor_id') = (to_jsonb(old) - 'tournament_id' - 'actor_id')
     and (new.tournament_id is null or new.tournament_id = old.tournament_id)
     and (new.actor_id is null or new.actor_id = old.actor_id) then
    return new;
  end if;
  raise exception 'Audit log entries are immutable' using errcode = '42501';
end $$;

-- Official draws can be removed only inside a trusted admin operation.
create or replace function private.guard_draw_delete()
returns trigger language plpgsql as $$
begin
  if private.is_trusted() then return old; end if;
  raise exception 'Official draws are permanent records. Cancel the draw (or archive the tournament) instead of deleting it.'
    using errcode = '42501';
end $$;

create or replace function private.guard_draw_update()
returns trigger language plpgsql as $$
begin
  if private.is_trusted() and new.draw_data is not distinct from old.draw_data then
    return new;                      -- e.g. performed_by set to null when a user is deleted
  end if;
  if new.draw_data is distinct from old.draw_data or new.tournament_id <> old.tournament_id
     or new.draw_type <> old.draw_type or new.performed_at <> old.performed_at then
    raise exception 'A draw result can never be modified. Cancel it (with a reason) and run a new draw.'
      using errcode = '42501';
  end if;
  if old.status = 'cancelled' then
    raise exception 'Cancelled draws are final' using errcode = '42501';
  end if;
  return new;
end $$;

-- players created only for rosters that no longer exist (no account, no other edition)
create or replace function private.delete_orphan_players()
returns int language plpgsql security definer set search_path = '' as $$
declare v_n int;
begin
  delete from public.players p
   where p.profile_id is null
     and not exists (select 1 from public.team_rosters r where r.player_id = p.id)
     and not exists (select 1 from public.match_events e where e.player_id = p.id or e.assist_player_id = p.id)
     and not exists (select 1 from public.tournament_awards a where a.player_id = p.id);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ---------------------------------------------------------------------
-- Delete a whole tournament (edition) and everything in it
-- ---------------------------------------------------------------------
create or replace function public.delete_tournament(p_tournament_id uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_t public.tournaments; v_teams int; v_matches int; v_players int;
begin
  perform private.require(private.is_admin(), 'Somente administradores');
  perform private.require(length(trim(coalesce(p_reason, ''))) >= 5, 'Informe o motivo (mínimo 5 caracteres)');
  select * into v_t from public.tournaments where id = p_tournament_id for update;
  if not found then raise exception 'Campeonato não encontrado'; end if;
  select count(*) into v_teams from public.teams where tournament_id = p_tournament_id;
  select count(*) into v_matches from public.matches where tournament_id = p_tournament_id;
  perform private.begin_trusted(p_reason);
  perform private.log_audit('tournament.deleted', 'tournament', v_t.id, null, to_jsonb(v_t),
                            jsonb_build_object('teams', v_teams, 'matches', v_matches), p_reason);
  update public.tournaments set champion_team_id = null where id = p_tournament_id;
  delete from public.match_events where tournament_id = p_tournament_id;
  update public.matches set next_match_id = null, next_match_slot = null, loser_next_match_id = null, loser_next_match_slot = null
   where tournament_id = p_tournament_id;
  delete from public.matches where tournament_id = p_tournament_id;
  delete from public.draws where tournament_id = p_tournament_id;
  delete from public.tournaments where id = p_tournament_id;
  v_players := private.delete_orphan_players();
  perform private.end_trusted();
  return jsonb_build_object('deleted', true, 'teams', v_teams, 'matches', v_matches, 'players_removed', v_players);
end $$;

-- ---------------------------------------------------------------------
-- Reset competition: keep teams and rosters, remove draw/matches/results
-- ---------------------------------------------------------------------
create or replace function public.reset_competition(p_tournament_id uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_matches int;
begin
  perform private.require(private.is_admin(), 'Somente administradores');
  perform private.require(length(trim(coalesce(p_reason, ''))) >= 5, 'Informe o motivo (mínimo 5 caracteres)');
  perform 1 from public.tournaments where id = p_tournament_id for update;
  if not found then raise exception 'Campeonato não encontrado'; end if;
  select count(*) into v_matches from public.matches where tournament_id = p_tournament_id;
  perform private.begin_trusted(p_reason);
  update public.tournaments set champion_team_id = null,
         status = case when status in ('live', 'completed', 'ready') then 'registration' else status end
   where id = p_tournament_id;
  delete from public.match_events where tournament_id = p_tournament_id;
  update public.matches set next_match_id = null, next_match_slot = null, loser_next_match_id = null, loser_next_match_slot = null
   where tournament_id = p_tournament_id;
  delete from public.matches where tournament_id = p_tournament_id;
  delete from public.tournament_rounds where tournament_id = p_tournament_id;
  delete from public.draws where tournament_id = p_tournament_id;
  delete from public.standings where tournament_id = p_tournament_id;
  delete from public.tournament_awards where tournament_id = p_tournament_id;
  delete from public.match_reopen_requests where tournament_id = p_tournament_id;
  update public.teams set group_name = null, seed = null where tournament_id = p_tournament_id;
  perform private.log_audit('tournament.reset', 'tournament', p_tournament_id, p_tournament_id, null,
                            jsonb_build_object('matches_removed', v_matches), p_reason);
  perform private.end_trusted();
  return jsonb_build_object('matches_removed', v_matches);
end $$;

-- ---------------------------------------------------------------------
-- Delete a team (roster, payments, its events; matches lose the team)
-- ---------------------------------------------------------------------
create or replace function public.delete_team(p_team_id uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_team public.teams; v_players int;
begin
  perform private.require(private.is_admin(), 'Somente administradores');
  perform private.require(length(trim(coalesce(p_reason, ''))) >= 5, 'Informe o motivo (mínimo 5 caracteres)');
  select * into v_team from public.teams where id = p_team_id for update;
  if not found then raise exception 'Time não encontrado'; end if;
  if exists (select 1 from public.matches where p_team_id in (home_team_id, away_team_id) and status in ('live', 'paused', 'completed')) then
    raise exception 'Este time já tem jogos iniciados ou encerrados. Use "Zerar jogos e sorteio" no campeonato antes de excluir o time.';
  end if;
  perform private.begin_trusted(p_reason);
  perform private.log_audit('team.deleted', 'team', v_team.id, v_team.tournament_id, to_jsonb(v_team), null, p_reason);
  update public.tournaments set champion_team_id = null where champion_team_id = p_team_id;
  update public.matches set winner_team_id = null where winner_team_id = p_team_id;
  delete from public.teams where id = p_team_id;
  v_players := private.delete_orphan_players();
  perform private.recalculate_standings(v_team.tournament_id);
  perform private.end_trusted();
  return jsonb_build_object('deleted', true, 'players_removed', v_players);
end $$;

create or replace function public.delete_payment(p_payment_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_pay public.team_payments; v_paid numeric; v_t public.tournaments;
begin
  perform private.require(private.is_admin(), 'Somente administradores');
  perform private.require(length(trim(coalesce(p_reason, ''))) >= 5, 'Informe o motivo (mínimo 5 caracteres)');
  select * into v_pay from public.team_payments where id = p_payment_id for update;
  if not found then raise exception 'Pagamento não encontrado'; end if;
  perform private.begin_trusted(p_reason);
  delete from public.team_payments where id = p_payment_id;
  -- a team that no longer has the minimum deposit goes back to pending
  select * into v_t from public.tournaments where id = v_pay.tournament_id;
  select coalesce(sum(amount), 0) into v_paid from public.team_payments where team_id = v_pay.team_id and status = 'confirmed';
  update public.teams set status = case
      when v_paid >= coalesce(v_t.registration_fee, 0) and v_paid > 0 then 'confirmed'
      when v_paid >= coalesce(v_t.registration_fee, 0) * coalesce((v_t.settings #>> '{registration,min_deposit_percent}')::numeric, 25) / 100 and v_paid > 0 then 'registered'
      else 'pending' end
   where id = v_pay.team_id and status in ('pending', 'registered', 'confirmed');
  perform private.end_trusted();
end $$;

-- ---------------------------------------------------------------------
-- Delete a user account (login). Their player history stays, without the
-- account link. Cannot delete yourself.
-- ---------------------------------------------------------------------
create or replace function public.delete_user_account(p_profile_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_p public.profiles;
begin
  perform private.require(private.is_admin(), 'Somente administradores');
  perform private.require(length(trim(coalesce(p_reason, ''))) >= 5, 'Informe o motivo (mínimo 5 caracteres)');
  if p_profile_id = auth.uid() then raise exception 'Você não pode excluir a sua própria conta'; end if;
  select * into v_p from public.profiles where id = p_profile_id;
  if not found then raise exception 'Usuário não encontrado'; end if;
  perform private.begin_trusted(p_reason);
  perform private.log_audit('user.deleted', 'profile', v_p.id, null, to_jsonb(v_p), null, p_reason);
  update public.invitations set status = 'revoked' where lower(email) = lower(v_p.email) and status in ('pending', 'sent');
  delete from auth.users where id = p_profile_id;      -- profile, captaincies cascade; players keep history
  perform private.end_trusted();
end $$;

revoke execute on function private.delete_orphan_players() from public, anon, authenticated;
revoke execute on function public.delete_tournament(uuid, text), public.reset_competition(uuid, text), public.delete_team(uuid, text),
  public.delete_payment(uuid, text), public.delete_user_account(uuid, text) from public, anon;
grant execute on function public.delete_tournament(uuid, text), public.reset_competition(uuid, text), public.delete_team(uuid, text),
  public.delete_payment(uuid, text), public.delete_user_account(uuid, text) to authenticated, service_role;
