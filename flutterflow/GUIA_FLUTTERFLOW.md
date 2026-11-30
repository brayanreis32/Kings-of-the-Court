# Guia de montagem no FlutterFlow

O backend (Supabase) já contém toda a regra de negócio, segurança e cálculo. O FlutterFlow é a camada de interface: **lê** tabelas/views (sempre filtradas por RLS) e **escreve** dados críticos apenas por RPC (`kotRpc`). Isso garante que nenhuma alteração da interface consiga burlar regras.

## 1. Configuração inicial

1. **Settings → Integrations → Supabase**: cole a *Project URL* e a *anon key* → **Get Schema**. Todas as tabelas e views `v_*` aparecem como tipos de linha.
2. **Settings → Authentication**: tipo *Supabase*, *Entry page* = `home` (portal público), *Logged in page* = `auth_router`.
3. **Theme Settings**: aplique cores e tipografia de [DESIGN_SYSTEM.md](DESIGN_SYSTEM.md). Fontes Google: Oswald e Inter.
4. **Custom Code**: crie os itens abaixo copiando os arquivos de `custom_code/`:

| Tipo | Nome | Arquivo | Parâmetros |
|---|---|---|---|
| Widget | `KOTTeamLogo` | `widgets/k_o_t_team_logo.dart` | logoUrl String?, teamName String, size double?, showRing bool? |
| Widget | `KOTBracketView` | `widgets/k_o_t_bracket_view.dart` | matches List<JSON>, onMatchTap Action(String matchId)? |
| Widget | `KOTDrawReveal` | `widgets/k_o_t_draw_reveal.dart` | drawData JSON, teams List<JSON>, stepMillis int?, autoplay bool? |
| Action | `kotRpc` | `actions/kot_rpc.dart` | functionName String, params JSON → retorna JSON |
| Action | `kotSubscribeTournament` | `actions/kot_realtime.dart` | tournamentId String, onChange Action |
| Action | `kotUnsubscribeTournament` | `actions/kot_realtime.dart` | tournamentId String |
| Action | `kotUploadImage` | `actions/kot_upload_image.dart` | file UploadedFile, bucket String, entityId String, kind String → JSON |

5. **Web → PWA**: ative *Progressive Web App*, nome "Kings of the Court", cor de tema `#0B0B0D`, ícone 512px (coroa dourada sobre preto).

## 2. App State

| Variável | Tipo | Persistida | Origem |
|---|---|---|---|
| `ctx` | JSON | não | `kotRpc('get_my_context', {})` após login |
| `role` | String | sim | `ctx.role` |
| `currentTournamentId` | String | sim | dropdown do header (default: `app_settings.active_tournament_slug`) |
| `myTeamId` | String | sim | `ctx.captain_of[0].team_id` ou `ctx.participations[0].team_id` |
| `myPlayerId` | String | sim | `ctx.player.id` |

## 3. Autenticação, convites e roteamento

| Página | Função |
|---|---|
| `login` (usada como admin_login / captain_login / player_login) | E-mail + senha (`Supabase Sign In`). Link "Esqueci minha senha". Após sucesso → `auth_router`. |
| `forgot_password` | Ação *Reset Password* do Supabase com redirect para `/reset-password`. |
| `reset_password` / `activate` | Página aberta pelo link do e-mail (convite ou recuperação): campo nova senha + confirmação → *Update Password*. Depois chama `kotRpc('link_my_account', {})` e vai para `auth_router`. |
| `auth_router` | On Page Load: `kotRpc('get_my_context')` → salva em App State → `Navigate to` `ctx.home` (`admin_dashboard`, `captain_dashboard` ou `player_dashboard`). Conta desativada (`profile.is_active = false`) → logout + aviso. |

**Guarda de rota**: em cada página privada, On Page Load verifica `role` (admin/operator → páginas admin; captain → área do capitão; player → área do jogador). A guarda é só UX: o servidor bloqueia de qualquer forma.

**Fluxo do participante** (individual, sem senha compartilhada):
1. Admin/capitão cadastra em *Participantes* → `kotRpc('add_participant', {p_team_id, p_full_name, p_email, p_jersey_number, p_position})`.
2. Se `needs_invite_email = true` → botão **Enviar convite** chama a Edge Function `send-invitation` (API Call `POST {SUPABASE_URL}/functions/v1/send-invitation`, header `Authorization: Bearer [authToken]`, body `{"invitation_id": "..."}`).
3. O jogador recebe o e-mail, abre `/activate`, define a senha e entra direto na área dele.
4. "Compartilhar convite": copie o texto "Você foi convidado para o Kings of the Court — verifique seu e-mail <email>" (o link em si é enviado só por e-mail, por segurança).

## 4. Menus por papel

| Papel | Itens |
|---|---|
| ADMIN | Dashboard, Campeonatos, Times, Jogadores, Capitães, Participantes, Sorteio, Jogos, Resultados, Classificação, Chaveamento, Artilharia, Estatísticas, Avisos, Histórico, Configurações (+ Auditoria) |
| OPERATOR | Dashboard, Jogos, Resultados, Classificação, Chaveamento, Artilharia, Times (consulta), Jogadores (consulta) |
| CAPTAIN | Dashboard, Meu time, Meu elenco, Participantes, Meus jogos, Calendário, Resultados, Classificação, Chaveamento, Artilharia, Avisos, Regulamento |
| PLAYER | Início, Meu perfil, Meu time, Meu elenco, Meus jogos, Resultados, Classificação, Chaveamento, Artilharia, Estatísticas, Avisos, Regulamento |

Desktop: `KOTSidebar` fixa. Mobile: `Drawer` + `BottomNavigationBar` com 4 atalhos (Início, Jogos, Tabela, Avisos).

## 5. Páginas — fontes de dados e ações

Convenção: **Q** = Backend Query (Supabase), **RPC** = `kotRpc(nome, params)`. Toda página com dados de campeonato chama `kotSubscribeTournament(currentTournamentId, onChange: Refresh Database Request)` no On Page Load.

### Admin

| Página | Q (leitura) | Ações (escrita) |
|---|---|---|
| `admin_dashboard` | `v_admin_dashboard` (1 linha) · `v_matches` (próximos: `status=scheduled`, ordem `scheduled_at`, limit 5) · `v_matches` (últimos: `status=completed`, ordem `finalized_at desc`, limit 5) · `v_standings` · `v_top_scorers` (limit 5) · `announcements` · `match_reopen_requests` pendentes | Aprovar/rejeitar reabertura: RPC `review_match_reopen` |
| `tournaments_list` | `tournaments` ordem `edition desc` | Arquivar: Update `status='archived'` |
| `tournament_create` / `tournament_details` | `tournaments` | Insert/Update direto (admin, RLS). Upload logo/banner: `kotUploadImage(file,'tournament-logos', id,'logo')` → Update `logo_url`. Configurações: formulário que monta o JSON `settings` (tempo, intervalos, quadras, pontuação, critérios de desempate arrastáveis, regras de cartões/WO, limite de jogadores). Regulamento: editor Markdown em `rules.content`. Publicar: `is_published=true`. |
| `teams_list` / `team_create` / `team_details` | `teams` filtro `tournament_id` · `v_team_stats` · `team_private` · `v_player_stats` · `v_matches` | Insert/Update/Delete direto (admin). Escudo: picker → preview local → `kotUploadImage(file,'team-logos', team.id,'crest')` → Update `logo_url`. Remover escudo: Update `logo_url = null`. |
| `players_list` / `player_create` | `players` + `player_private` · `v_player_history` | `add_participant` (vincula a time) |
| `captains_list` | `teams` + `team_captains` + `profiles` | RPC `set_team_captain` (perfil existente ou e-mail → convite) · `remove_team_captain` (motivo) |
| `participants` | RPC `get_team_participants(p_team_id)` (status: sem e-mail / não convidado / convidado / ativo) · `roster_change_requests` pendentes | `add_participant`, `create_invitation`, `send-invitation`, `revoke_invitation`, `update_roster_entry`, `remove_roster_entry` (motivo), `review_roster_change`, `approve_roster_entry` |
| `draw_screen` | `teams` do campeonato · `draws` (histórico, incl. cancelados) | 1. Selecionar times (checkbox) e, se mata-mata, marcar "entrada direta" → RPC `perform_draw(p_tournament_id, p_team_ids, p_options {bye_team_ids \| group_count \| seeded_team_ids})` · 2. Exibir `KOTDrawReveal(drawData)` · 3. **Confirmar** `confirm_draw` · 4. **Publicar** `publish_draw` · **Cancelar** `ConfirmDialog(requireReason)` → `cancel_draw(p_draw_id, p_reason)` |
| `matches_list` | `v_matches` com filtros (fase, status, data, quadra) | Gerar calendário: `generate_schedule(p_tournament_id, p_start_at, p_options)` · Reagendar: `reschedule_match(id, data, quadra, motivo)` (cria aviso automático) · Criar jogo avulso: Insert `matches` · Mata-mata após grupos: `generate_knockout_from_groups` |
| `match_details` | `v_matches` (1) · `v_match_events` | Status: `set_match_status` |
| `result_entry` (admin e operador) | `v_matches` do dia · `v_match_events` · `v_player_stats` do time (para escolher o jogador) | Iniciar: `set_match_status(id,'live')` · Gol/cartão: `add_match_event(p_match_id, p_team_id, p_event_type, p_player_id, p_minute, p_description)` · Desfazer: `remove_match_event` · Ajuste manual: `update_match_score` · Pausar/retomar · **Finalizar**: `ConfirmDialog` → `finalize_match(p_match_id, p_home_score, p_away_score, p_home_penalties, p_away_penalties, p_decided_by, p_winner_team_id, p_notes)`. Empate no mata-mata abre o formulário de pênaltis. W.O.: `p_decided_by='walkover'` + vencedor. · Reabrir (admin): `reopen_match(id, motivo)`; operador: `request_match_reopen` |
| `standings_screen` | `v_standings` (agrupar por `group_name`) · RPC `get_unresolved_ties` | `recalculate_standings` · Sorteio de desempate: `set_draw_lot_order(ids ordenados, motivo)` |
| `bracket_screen` | `v_matches` filtro `stage='knockout'` → `KOTBracketView` | Toque no jogo → `match_details` |
| `announcements_screen` | `announcements` | Insert/Update direto (categoria, público: public/participants/captains/team/staff, time, fixado, publicado) |
| `statistics_screen` | `v_tournament_stats`, `v_team_stats`, `v_player_stats`, `v_top_scorers` | — |
| `history` | `v_tournament_champions` (todas as edições), `v_club_history`, `v_player_history` | Premiações manuais: `set_award` (melhor jogador, melhor goleiro) |
| `audit_logs` | `audit_logs` (somente admin) com filtros ação/entidade/usuário/período, paginação | Somente leitura (imutável) |
| `settings` | `app_settings` · `profiles` (usuários) | `set_user_role`, `set_operator_permissions`, `set_account_active`, `create_staff_invitation` + `send-invitation` |

### Capitão

| Página | Q | Ações |
|---|---|---|
| `captain_dashboard` | `teams` (meu time) · `v_matches` (próximo / último do meu time: `home_team_id = myTeamId OR away_team_id = myTeamId`) · `v_team_stats` · `v_my_announcements` | — |
| `my_team` | `teams`, `v_team_stats`, `team_private` (editar contato) | Update `team_private` (RLS permite ao capitão) |
| `my_roster` | `v_player_stats` filtro `team_id` | `update_roster_entry` (camisa/posição) · `add_participant` (se permitido) · `request_roster_change` |
| `participants` | RPC `get_team_participants(myTeamId)` | `create_invitation`, `send-invitation`, `revoke_invitation` |
| `my_matches`, `results`, `standings`, `bracket`, `statistics`, `announcements`, `rules` | mesmas views do portal, filtradas por `currentTournamentId` / `myTeamId` | somente leitura |

### Jogador

| Página | Q | Ações |
|---|---|---|
| `player_dashboard` | `ctx.player` + `ctx.participations[0]` · `v_player_stats` (eu) · `v_matches` (próximo/último do meu time) · `v_my_announcements` | — |
| `player_profile` | `players` (eu) · `player_private` (eu) · `v_player_history` | Update foto (`kotUploadImage(file,'player-photos', myPlayerId,'photo')` → Update `players.photo_url`), telefone em `player_private`, nome/telefone em `profiles` |
| demais | iguais às do capitão, somente leitura | — |

### Portal público (sem login)

| Página | Q |
|---|---|
| `home` | `app_settings.branding` · `tournaments` publicado atual · `v_matches` próximos/últimos · `v_standings` (top 5) · `KOTBracketView` resumido · `v_top_scorers` (top 5) · `teams` |
| `tournament` | `tournaments` + `v_tournament_stats` |
| `matches` / `match_details` | `v_matches`, `v_match_events` |
| `standings` | `v_standings` + legenda dos critérios (lida de `tournaments.settings.tiebreakers`) |
| `teams` / `team_details` | `teams`, `v_team_stats`, `v_player_stats` (elenco), `v_matches` |
| `players` / `top_scorers` | `v_player_stats`, `v_top_scorers` |
| `bracket` | `KOTBracketView` |
| `rules` | `tournaments.rules.content` (Markdown) + PDF em `documents/{tournament_id}/` |
| `champion` | `v_tournament_champions` (escudo, campeão, vice, placar da final, artilheiro, melhor jogador, melhor goleiro) |
| `history` | `v_tournament_champions` (todas as edições) |

Rotas públicas com *slug*: `/t/:slug` (FlutterFlow → Page Parameters + Deep Linking).

## 6. Realtime

`kotSubscribeTournament` assina `matches`, `match_events`, `standings`, `draws`, `announcements`, `tournament_awards` e `tournaments` filtrados pelo campeonato. Quando o operador salva um gol, o placar, a classificação, o chaveamento e a artilharia atualizam no portal, na área do capitão e do jogador sem recarregar. O Realtime respeita RLS, então ninguém recebe dados que não pode ver.

## 7. Responsividade

- Use *Responsive Visibility* para alternar `StandingsTable(compact)` no mobile.
- Listas de jogos: Grid 3 colunas (desktop), 2 (tablet), 1 (mobile).
- Lançamento de resultado no mobile: botões grandes (56px) "Gol Casa", "Gol Fora", "Cartão" e placar fixo no topo — pensado para o operador na beira da quadra.
- `KOTBracketView` tem zoom/pan (pinch no celular).
