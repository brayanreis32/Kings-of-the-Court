# Referência de RPCs

Chamadas via `supabase.rpc(nome, params)` (no FlutterFlow: `kotRpc(nome, params)`). Todas exigem usuário autenticado e validam permissão no servidor. Erros retornam mensagem clara (`kotRpc` traduz para português).

## Sessão e acesso

| RPC | Parâmetros | Quem | Retorno |
|---|---|---|---|
| `get_my_context` | — | qualquer logado | JSON: `profile`, `role`, `home` (página inicial), `player`, `participations[]`, `captain_of[]` |
| `link_my_account` | — | qualquer logado | nº de convites vinculados ao e-mail da conta |
| `set_user_role` | `p_profile_id`, `p_role`, `p_reason?` | admin | profile (não permite remover o próprio admin) |
| `set_operator_permissions` | `p_profile_id`, `p_permissions` (JSON) | admin | profile |
| `set_account_active` | `p_profile_id`, `p_active`, `p_reason` | admin | profile |
| `create_staff_invitation` | `p_email`, `p_role` (`operator`/`admin`) | admin | invitation → enviar com `send-invitation` |

## Times, capitães, elenco e convites

| RPC | Parâmetros | Quem |
|---|---|---|
| `set_team_captain` | `p_team_id`, `p_profile_id?`, `p_email?`, `p_primary=true` | admin |
| `remove_team_captain` | `p_team_id`, `p_profile_id`, `p_reason` | admin |
| `add_participant` | `p_team_id`, `p_full_name`, `p_email?`, `p_jersey_number?`, `p_position?` (`goalkeeper/defender/midfielder/forward`), `p_phone?`, `p_existing_player_id?`, `p_make_captain=false` | admin; capitão do time se `settings.captains_can_add_players` |
| `update_roster_entry` | `p_roster_id`, `p_jersey_number?`, `p_position?`, `p_status?` | admin; capitão (sem `p_status`) |
| `approve_roster_entry` | `p_roster_id` | admin |
| `remove_roster_entry` | `p_roster_id`, `p_reason` | admin |
| `request_roster_change` | `p_team_id`, `p_request_type` (`add_player/remove_player/update_player/change_jersey`), `p_player_id?`, `p_payload`, `p_notes?` | capitão |
| `review_roster_change` | `p_request_id`, `p_approve`, `p_notes?` | admin (aplica a mudança) |
| `get_team_participants` | `p_team_id` | admin/operador; capitão do time. `access_status`: `no_email`, `not_invited`, `invited`, `active` |
| `create_invitation` | `p_roster_id`, `p_email?` | admin; capitão do time |
| `revoke_invitation` | `p_invitation_id` | admin; capitão do time |
| `can_send_invitation` | `p_invitation_id` | usado pela Edge Function |

Edge Function: `POST /functions/v1/send-invitation` `{ "invitation_id": "...", "redirect_to"?: "https://seu-app/activate" }` com `Authorization: Bearer <jwt do usuário>`.

## Sorteio, chaveamento e calendário

| RPC | Parâmetros | Observações |
|---|---|---|
| `perform_draw` | `p_tournament_id`, `p_team_ids?` (padrão: todos inscritos/confirmados), `p_options` | Mata-mata: `{"bye_team_ids": [...]}` (entrada direta). Grupos: `{"group_count": 2, "seeded_team_ids": [...]}` (cabeças de chave). Cria sorteio **pendente** com `draw_data.sequence` para a animação |
| `confirm_draw` | `p_draw_id` | Gera fases e jogos; campeonato → `ready` |
| `publish_draw` | `p_draw_id` | Visível no portal |
| `cancel_draw` | `p_draw_id`, `p_reason` (mín. 5) | Pendente: livre. Confirmado: só se nenhum jogo começou (remove jogos gerados) |
| `generate_knockout_from_groups` | `p_tournament_id`, `p_qualifiers_per_group?`, `p_force=false` | 1ºA × 2ºB, 1ºB × 2ºA… |
| `generate_schedule` | `p_tournament_id`, `p_start_at`, `p_options?`, `p_only_unscheduled=true` | Usa duração + intervalo, intervalo entre jogos, descanso mínimo por time, nº/nome de quadras, janela diária e fuso. Jogo de mata-mata espera os jogos que o alimentam |
| `reschedule_match` | `p_match_id`, `p_scheduled_at`, `p_venue?`, `p_reason?`, `p_announce=true` | Gera aviso "Alteração de horário" |

## Jogo

| RPC | Parâmetros | Quem |
|---|---|---|
| `set_match_status` | `p_match_id`, `p_status` (`live/paused/scheduled/postponed/cancelled`), `p_reason?` | operador/admin (cancelar: admin). Adiar/cancelar exigem motivo |
| `add_match_event` | `p_match_id`, `p_team_id`, `p_event_type` (`goal/penalty_goal/own_goal/yellow_card/red_card/penalty_miss/other`), `p_player_id?`, `p_minute?`, `p_description?` | operador/admin; atualiza o placar automaticamente (configurável). `own_goal`: `p_team_id` = time do jogador que marcou contra |
| `remove_match_event` | `p_event_id`, `p_reason?` | operador/admin |
| `update_match_score` | `p_match_id`, `p_home_score`, `p_away_score` | operador/admin |
| `finalize_match` | `p_match_id`, `p_home_score?`, `p_away_score?`, `p_home_penalties?`, `p_away_penalties?`, `p_decided_by?` (`walkover`/`draw_lot`), `p_winner_team_id?`, `p_notes?` | operador/admin |
| `reopen_match` | `p_match_id`, `p_reason` | admin |
| `request_match_reopen` | `p_match_id`, `p_reason` | operador |
| `review_match_reopen` | `p_request_id`, `p_approve`, `p_notes?` | admin |

## Classificação e premiações

| RPC | Parâmetros | Quem |
|---|---|---|
| `recalculate_standings` | `p_tournament_id` | operador/admin |
| `get_unresolved_ties` | `p_tournament_id` | todos (inclusive público) |
| `set_draw_lot_order` | `p_tournament_id`, `p_team_ids` (do melhor para o pior), `p_reason` | admin |
| `set_award` | `p_tournament_id`, `p_award_type` (`best_player/best_goalkeeper/fair_play/third_place`…), `p_player_id?`, `p_team_id?`, `p_notes?` | admin |

## Views (leitura)

`v_matches`, `v_match_events`, `v_standings`, `v_top_scorers`, `v_player_stats`, `v_team_stats`, `v_tournament_stats`, `v_admin_dashboard`, `v_tournament_champions`, `v_club_history`, `v_player_history`, `v_my_announcements`. Todas com `security_invoker`: cada usuário só vê o que o RLS permite.
