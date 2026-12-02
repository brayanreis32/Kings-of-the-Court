-- =====================================================================
-- KINGS OF THE COURT — 1400 TERMS: NO MINIMUM AGE
-- No minimum age; each team is responsible for its players (including
-- parental authorization for minors). Applies to new acceptances only:
-- copies already accepted stay exactly as they were.
-- =====================================================================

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
       'Cada time é responsável pelos seus jogadores. Não há idade mínima: no caso de menores de idade, o time responde pela autorização dos pais ou responsáveis. '
       || 'Cada jogador participa por sua conta e risco, ciente de que o futebol envolve risco de lesões, e declara estar em condições de saúde para jogar. '
       || 'A organização e o local não se responsabilizam por lesões, acidentes, perda ou furto de objetos. '
       || 'O capitão declara que informou todos os jogadores do seu elenco sobre este regulamento e estes termos. '
       || 'Os participantes autorizam o uso gratuito de fotos e vídeos do torneio na divulgação do Kings of the Court.'),
    'payment', format('Inscrição de US$ %s por equipe. O sinal mínimo de %s%% garante a vaga e não é reembolsável. Desistência após a inscrição não dá direito a reembolso.',
                      coalesce(to_char(t.registration_fee, 'FM999G999D00'), '0'),
                      coalesce((t.settings #>> '{registration,min_deposit_percent}')::numeric, 25)),
    'rules', coalesce(t.rules ->> 'content', ''))
  from public.tournaments t where t.id = p_tournament_id
$$;

revoke execute on function private.terms_snapshot(uuid) from public, anon, authenticated;
