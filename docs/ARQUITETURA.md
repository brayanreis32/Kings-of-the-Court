# Arquitetura — Kings of the Court

```
┌──────────────── Web app React (GitHub Pages · responsivo · instalável como PWA) ──────────┐
│  Portal público  │  Área do jogador  │  Área do capitão  │  Painel admin / operador        │
│  lê tabelas e views (RLS)  ·  escreve dados críticos só via RPC (rpc.ts)  ·  Realtime     │
└───────────────┬───────────────────────────────┬───────────────────────────┬──────────────┘
                │ PostgREST (REST/RPC)          │ Realtime (postgres_changes)│ Storage
┌───────────────▼───────────────────────────────▼───────────────────────────▼──────────────┐
│ Supabase                                                                                   │
│  Auth (e-mail/senha, convite, recuperação)  →  trigger cria profile + vincula convite      │
│  PostgreSQL                                                                                │
│   public  : tabelas + views v_* (security_invoker) + RPCs SECURITY DEFINER                 │
│   private : predicados de permissão, motor do campeonato, auditoria (não exposto na API)   │
│  Edge Function send-invitation (service role, só após autorização pelo JWT do chamador)    │
│  Storage: tournament-logos, tournament-banners, team-logos, player-photos, documents       │
└────────────────────────────────────────────────────────────────────────────────────────────┘
```

## Decisões principais

1. **Regras críticas dentro do Postgres (RPC), não no app.** Sorteio, finalização, avanço no chaveamento, classificação e reabertura rodam em uma única transação. Se qualquer passo falha, nada é gravado — impossível ficar com placar salvo e classificação desatualizada.
2. **Sem políticas de escrita para dados de competição.** `match_events`, `standings`, `draws`, `audit_logs`, `invitations` e as tabelas de solicitações não têm política de INSERT/UPDATE/DELETE e o privilégio foi revogado de `anon`/`authenticated`. Só as RPCs (que validam permissão) escrevem.
3. **Travas por trigger.** Jogo finalizado não muda (nem pelo admin via tabela) sem `reopen_match` com motivo; `draw_data` nunca muda depois de criado; `audit_logs` é imutável (UPDATE/DELETE/TRUNCATE bloqueados para todos); usuário não altera o próprio `role`.
4. **Dados privados separados.** E-mail/telefone/nascimento de jogadores ficam em `player_private`; contato e observações do time em `team_private`. Assim o elenco pode ser público sem vazar dados pessoais.
5. **Multi-edição.** Cada `tournament` é uma edição independente. `players` é a pessoa (permanente); `team_rosters` é a participação por edição; `clubs` liga o mesmo time entre edições para o histórico.
6. **Classificação materializada** (`standings`) recalculada a cada finalização/reabertura; artilharia, cartões e estatísticas são **views** sempre atuais (inclusive durante o jogo ao vivo).

## Modelo de dados

```mermaid
erDiagram
  profiles ||--o| players : "conta do jogador"
  profiles ||--o{ team_captains : capitão
  tournaments ||--o{ teams : ""
  tournaments ||--o{ tournament_rounds : fases
  tournaments ||--o{ matches : ""
  tournaments ||--o{ draws : sorteios
  tournaments ||--o{ standings : ""
  tournaments ||--o{ announcements : ""
  tournaments ||--o{ tournament_awards : premiações
  clubs ||--o{ teams : "mesmo clube entre edições"
  teams ||--|| team_private : contato
  teams ||--o{ team_rosters : elenco
  teams ||--o{ team_captains : ""
  players ||--|| player_private : "dados pessoais"
  players ||--o{ team_rosters : participações
  tournament_rounds ||--o{ matches : ""
  matches ||--o{ match_events : "gols, cartões"
  matches |o--o| matches : "next_match_id (vencedor) / loser_next_match_id (3º lugar)"
  draws ||--o{ matches : "gerados pelo sorteio"
  invitations }o--|| players : ""
  roster_change_requests }o--|| teams : ""
  match_reopen_requests }o--|| matches : ""
  audit_logs }o--o| tournaments : ""
```

Integridade entre edições: chaves estrangeiras **compostas** `(team_id, tournament_id)` em elenco, jogos, eventos e classificação impedem, por exemplo, que um jogo da Edição 2 use um time da Edição 1. Índices únicos garantem 1 time por jogador por edição, camisa única por time, 1 sorteio ativo por tipo, 1 capitão principal por time.

## Matriz de permissões (aplicada no servidor)

| Ação | Público | Jogador | Capitão | Operador | Admin |
|---|:-:|:-:|:-:|:-:|:-:|
| Ver campeonato publicado, jogos, classificação, chaveamento, artilharia, campeão | ✔ | ✔ | ✔ | ✔ | ✔ |
| Ver campeonato não publicado | | se participa | se participa | ✔ | ✔ |
| Ver dados pessoais de jogadores | | os próprios | do seu time | ✔ | ✔ |
| Ver contato/observações do time | | | o seu | ✔ | ✔ |
| Editar foto própria | | ✔ | ✔ | | ✔ |
| Adicionar jogador / camisa / posição | | | seu time, se permitido | | ✔ |
| Remover jogador, mudar status de participação | | | solicita | | ✔ |
| Ver status de acesso e enviar convites | | | seu time | | ✔ |
| Mudar status do jogo, lançar gols/cartões, finalizar | | | | ✔ (configurável) | ✔ |
| Reabrir jogo finalizado | | | | solicita | ✔ (motivo) |
| Sorteio (executar, confirmar, publicar, cancelar) | | | | | ✔ |
| Calendário, reagendamento, criar jogos | | | | | ✔ |
| Campeonatos, times, escudos, avisos, premiações | | | | | ✔ |
| Papéis, permissões, ativar/desativar contas | | | | | ✔ |
| Ler auditoria | | | | | ✔ |
| Apagar/alterar auditoria | | | | | ninguém |

Permissões do operador (padrão `true`): `match_status`, `match_score`, `match_events`, `match_finalize`, `request_reopen`, `view_teams`, `view_players`. Padrão `false`: `match_reopen`. O admin altera por operador com `set_operator_permissions(profile_id, {"match_finalize": false, ...})`.

## "Edge Functions" pedidas → onde estão

A especificação pedia funções de servidor para várias operações. Elas foram implementadas como **RPCs Postgres SECURITY DEFINER** porque precisam ser atômicas (várias tabelas na mesma transação) e porque cada chamada de Edge Function que escreve em várias tabelas pela API não seria transacional. Apenas o que exige a *service role* do Auth ficou em Edge Function.

| Pedido | Implementação |
|---|---|
| Confirmar sorteio | `confirm_draw` |
| Cancelar sorteio | `cancel_draw` (motivo obrigatório; após jogos iniciados é bloqueado) |
| Gerar confrontos | `perform_draw` + `confirm_draw` (mata-mata, grupos, pontos corridos), `generate_knockout_from_groups` |
| Finalizar partida | `finalize_match` |
| Reabrir partida | `reopen_match`, `request_match_reopen`, `review_match_reopen` |
| Recalcular classificação | `recalculate_standings` (automático na finalização) |
| Atualizar artilharia | view `v_top_scorers` (sempre atual) + prêmio `top_scorer` ao encerrar |
| Avançar vencedor | dentro de `finalize_match` (vencedor → `next_match_id`, perdedor → disputa de 3º) |
| Validar desempates | `get_unresolved_ties`, `set_draw_lot_order` |
| Validar permissões | `private.has_permission`, `is_admin`, `is_team_captain`… usados em RLS e RPCs |
| Registrar auditoria | `private.log_audit` + triggers em jogos, eventos, times, elencos, capitães, perfis, campeonatos, prêmios |
| Enviar convite / criar conta | **Edge Function** `send-invitation` |

## Mata-mata com qualquer número de times

`private.build_knockout` usa a chave de potência de 2 imediatamente superior e o posicionamento padrão de cabeças de chave (1×16, 8×9, 4×13…). Os melhores colocados (ou os times escolhidos como "entrada direta" no sorteio) recebem *bye*. Exemplo com 10 times: chave de 16 → 6 byes → **Preliminar** com 2 jogos (4 times), 6 times entram direto nas **quartas**. Com 12 times: 4 jogos preliminares, 4 byes. Com 8: quartas direto. Com 20: chave de 32, 12 byes, 4 jogos preliminares antes das oitavas.

## Classificação e desempate

Critérios configuráveis por edição em `settings.tiebreakers`, aplicados em ordem: `points`, `wins`, `goal_difference`, `goals_for`, `goals_against`, `head_to_head`, `head_to_head_goal_difference`, `fair_play`, `draw_lot`. O confronto direto só considera os times **ainda empatados** em todos os critérios anteriores (mini-tabela). Empates que persistem aparecem em `get_unresolved_ties` para o admin registrar o sorteio com `set_draw_lot_order` (auditado).

## Finalização de jogo (passo a passo)

1. valida status e times definidos · 2. valida placar (não negativo, não menor que os gols registrados; modo estrito opcional exige gol a gol) · 3. define vencedor (pênaltis/sorteio obrigatórios em empate de mata-mata; W.O. com placar configurável) · 4. grava e trava o jogo · 5. avança vencedor/perdedor no chaveamento · 6. recalcula classificação · 7. atualiza status da fase · 8. define campeão, vice e artilheiro quando a competição termina · 9. registra auditoria. Tudo numa transação; o Realtime propaga as mudanças.
