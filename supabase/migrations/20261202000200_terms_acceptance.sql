-- =====================================================================
-- KINGS OF THE COURT — 1300 RULES / TERMS ACCEPTANCE
-- The captain must accept the regulations, tie-breakers, walkover rule,
-- code of conduct and liability/image terms when registering. An exact
-- copy of what was accepted is stored with date, account, IP and device,
-- so it can be shown later if there is a dispute.
-- =====================================================================

create table public.rule_acceptances (
  id            uuid primary key default gen_random_uuid(),
  tournament_id uuid not null references public.tournaments(id) on delete cascade,
  team_id       uuid not null,
  profile_id    uuid references public.profiles(id) on delete set null,
  accepted_name text not null,
  accepted_email text,
  terms         jsonb not null,             -- exact snapshot shown and accepted
  terms_hash    text not null,              -- md5 of the snapshot
  ip            text,
  user_agent    text,
  accepted_at   timestamptz not null default now(),
  foreign key (team_id, tournament_id) references public.teams(id, tournament_id) on delete cascade
);
create index rule_acceptances_team_idx on public.rule_acceptances (team_id, accepted_at desc);
alter table public.rule_acceptances enable row level security;
create policy rule_acceptances_select on public.rule_acceptances for select to authenticated
  using (private.is_admin() or private.is_team_captain(team_id));
revoke insert, update, delete, truncate on public.rule_acceptances from anon, authenticated;
-- acceptances are evidence: never changed
create or replace function private.rule_acceptances_immutable()
returns trigger language plpgsql as $$
begin
  if (to_jsonb(new) - 'profile_id') = (to_jsonb(old) - 'profile_id') and new.profile_id is null then
    return new;                      -- account deleted: the evidence stays
  end if;
  raise exception 'Aceites de regulamento não podem ser alterados' using errcode = '42501';
end $$;
create trigger rule_acceptances_immutable before update on public.rule_acceptances
  for each row execute function private.rule_acceptances_immutable();

-- ---------------------------------------------------------------------
-- The terms, built from the tournament (single source of truth for the
-- registration page and for the stored copy).
-- ---------------------------------------------------------------------
create or replace function private.default_conduct_text()
returns text language sql immutable as $$
  select
'TOLERÂNCIA ZERO. Não são aceitos, dentro ou fora de campo, por jogadores, comissão ou torcida do time:
- agressão física, tentativa de agressão, briga ou empurrões;
- ameaças, intimidação ou ofensas a árbitros, organização, adversários ou público;
- racismo, injúria racial, homofobia, xenofobia, machismo ou qualquer forma de discriminação;
- desacato ou desrespeito à arbitragem e à organização;
- consumo de álcool ou drogas na quadra, entrada de armas ou danos ao local.

PENALIDADES. O jogador envolvido é expulso do torneio na hora, sem direito a recurso. Conforme a gravidade, o time pode ser eliminado, perder os pontos dos jogos e ficar impedido de jogar edições futuras. Não há reembolso da inscrição. Casos de crime são comunicados à polícia.

RESPONSABILIDADE. O capitão responde pelo comportamento do seu time e da sua torcida.'
$$;

create or replace function private.tiebreak_label(p_key text)
returns text language sql immutable as $$
  select case p_key
    when 'points' then 'Pontos' when 'wins' then 'Número de vitórias' when 'goal_difference' then 'Saldo de gols'
    when 'goals_for' then 'Gols marcados' when 'goals_against' then 'Menos gols sofridos'
    when 'head_to_head' then 'Confronto direto (entre os times empatados)'
    when 'head_to_head_goal_difference' then 'Saldo de gols no confronto direto'
    when 'fair_play' then 'Disciplina: menos cartões (amarelo = 1 ponto, vermelho = 3)'
    when 'draw_lot' then 'Sorteio' else p_key end
$$;

create or replace function private.terms_snapshot(p_tournament_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'tournament', t.name, 'edition', t.edition,
    'version', to_char(t.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'points', jsonb_build_object('win', coalesce((t.settings #>> '{points,win}')::int, 3),
                                 'draw', coalesce((t.settings #>> '{points,draw}')::int, 1),
                                 'loss', coalesce((t.settings #>> '{points,loss}')::int, 0)),
    'tiebreakers', (select jsonb_agg(private.tiebreak_label(k) order by o)
                    from jsonb_array_elements_text(coalesce(t.settings -> 'tiebreakers',
                         '["points","wins","goal_difference","goals_for","head_to_head","fair_play","draw_lot"]')) with ordinality x(k, o)),
    'knockout_tie', 'No mata-mata, empate no tempo normal é decidido nos pênaltis.',
    'walkover', format('O time tem %s minutos de tolerância a partir do horário marcado para estar em campo, pronto para jogar. '
                       'Passado esse tempo, perde por W.O. (%s x %s para o adversário).',
                       coalesce((t.settings #>> '{walkover,tolerance_minutes}')::int, 5),
                       coalesce((t.settings #>> '{walkover,score_for}')::int, 3),
                       coalesce((t.settings #>> '{walkover,score_against}')::int, 0)),
    'conduct', coalesce(nullif(t.settings #>> '{registration,conduct_text}', ''), private.default_conduct_text()),
    'liability', coalesce(nullif(t.settings #>> '{registration,liability_text}', ''),
       'Cada jogador participa por sua conta e risco, ciente de que o futebol envolve risco de lesões, e declara estar em condições de saúde para jogar. '
       || 'A organização e o local não se responsabilizam por lesões, acidentes, perda ou furto de objetos. '
       || 'O capitão declara que informou todos os jogadores do seu elenco sobre este regulamento e estes termos. '
       || 'Os participantes autorizam o uso gratuito de fotos e vídeos do torneio na divulgação do Kings of the Court.'),
    'payment', format('Inscrição de US$ %s por equipe. O sinal mínimo de %s%% garante a vaga e não é reembolsável. Desistência após a inscrição não dá direito a reembolso.',
                      coalesce(to_char(t.registration_fee, 'FM999G999D00'), '0'),
                      coalesce((t.settings #>> '{registration,min_deposit_percent}')::numeric, 25)),
    'rules', coalesce(t.rules ->> 'content', ''))
  from public.tournaments t where t.id = p_tournament_id
$$;

-- Public: the terms shown on the registration page
create or replace function public.get_terms(p_slug text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select private.terms_snapshot(t.id) from public.tournaments t where t.slug = lower(p_slug)
$$;

create or replace function private.record_acceptance(p_team_id uuid, p_profile_id uuid, p_ip text, p_user_agent text)
returns public.rule_acceptances language plpgsql security definer set search_path = '' as $$
declare v_team public.teams; v_terms jsonb; v_p public.profiles; v_row public.rule_acceptances;
begin
  select * into v_team from public.teams where id = p_team_id;
  select * into v_p from public.profiles where id = p_profile_id;
  v_terms := private.terms_snapshot(v_team.tournament_id);
  insert into public.rule_acceptances (tournament_id, team_id, profile_id, accepted_name, accepted_email, terms, terms_hash, ip, user_agent)
  values (v_team.tournament_id, p_team_id, p_profile_id, coalesce(nullif(v_p.full_name, ''), v_p.email, 'Capitão'), v_p.email,
          v_terms, md5(v_terms::text), left(p_ip, 100), left(p_user_agent, 400))
  returning * into v_row;
  perform private.log_audit('terms.accepted', 'team', p_team_id, v_team.tournament_id, null,
                            jsonb_build_object('acceptance_id', v_row.id, 'hash', v_row.terms_hash, 'ip', v_row.ip));
  return v_row;
end $$;

-- Captain accepts (teams registered before this feature, or after a rules change)
create or replace function public.accept_terms(p_team_id uuid, p_user_agent text default null)
returns public.rule_acceptances language plpgsql security definer set search_path = '' as $$
begin
  perform private.require(private.is_team_captain(p_team_id), 'Somente o capitão do time pode aceitar o regulamento');
  return private.record_acceptance(p_team_id, auth.uid(),
           nullif(split_part(coalesce(current_setting('request.headers', true)::jsonb ->> 'x-forwarded-for', ''), ',', 1), ''),
           p_user_agent);
end $$;

-- Registration now requires acceptance (wrapper keeps the existing logic)
alter function public.register_team_service(uuid, jsonb) rename to register_team_service_core;
revoke execute on function public.register_team_service_core(uuid, jsonb) from public, anon, authenticated, service_role;
alter function public.register_team_service_core(uuid, jsonb) set schema private;

create or replace function public.register_team_service(p_user_id uuid, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_res jsonb;
begin
  if not coalesce((p_payload ->> 'accept_terms')::boolean, false) or not coalesce((p_payload ->> 'accept_liability')::boolean, false) then
    raise exception 'É preciso aceitar o regulamento, os critérios de desempate, o código de conduta e o termo de responsabilidade';
  end if;
  v_res := private.register_team_service_core(p_user_id, p_payload);
  perform private.record_acceptance((v_res ->> 'team_id')::uuid, p_user_id, p_payload ->> 'ip', p_payload ->> 'user_agent');
  return v_res;
end $$;

revoke execute on function private.default_conduct_text(), private.tiebreak_label(text), private.terms_snapshot(uuid),
  private.record_acceptance(uuid, uuid, text, text) from public, anon, authenticated;
revoke execute on function public.get_terms(text), public.accept_terms(uuid, text), public.register_team_service(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.get_terms(text) to anon, authenticated, service_role;
grant execute on function public.accept_terms(uuid, text) to authenticated, service_role;
grant execute on function public.register_team_service(uuid, jsonb) to service_role;
