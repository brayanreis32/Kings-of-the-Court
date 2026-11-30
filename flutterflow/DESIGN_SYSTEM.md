# Design System — KINGS OF THE COURT

> THE BATTLE FOR THE CROWN

Visual de competição profissional: fundo preto profundo, azul-marinho para estrutura, dourado apenas para o que importa (líder, campeão, ação principal, jogo ao vivo), prata para informação secundária. Sem emojis na interface; ícones Material Symbols (Rounded, peso 400).

## 0. Logo oficial

Arquivos em `flutterflow/assets/`:

| Arquivo | Uso |
|---|---|
| `kotc-logo.png` (1254×1254) | Original. Banner, página do campeão, cards de compartilhamento |
| `kotc-logo-512.png` | Ícone do PWA (512), splash, cabeçalho do portal |
| `kotc-logo-192.png` | Ícone do PWA (192), sidebar, favicon |

No FlutterFlow: **Assets → Upload** os três arquivos; use o 512 em *Settings → App Icon / PWA icon*. Também envie o original para o bucket `tournament-logos/{tournament_id}/logo.png` e grave a URL em `tournaments.logo_url` (o portal mostra o logo da edição).

O logo tem fundo escuro texturizado (não transparente). Ele funciona sobre `#0B0B0D`; em tamanhos menores que 40px use-o recortado em quadrado com raio 6. Para uso sobre fundos claros ou como marca d'água, peça ao designer uma versão PNG com fundo transparente.

O azul do logo é um azul royal mais saturado que a paleta (`≈ #1F3FBF`). Mantenha a paleta definida (`#14243A` / `#1E3A5F`) na interface e reserve esse azul apenas para detalhes de marca (faixa diagonal do banner do portal, por exemplo).

## 1. Tokens de cor

Configure em **FlutterFlow → Theme Settings → Colors**. O app é *dark-first*; o portal público usa o mesmo tema.

| Token FlutterFlow | Hex | Uso |
|---|---|---|
| `primary` | `#C9A227` | Botão principal, destaque, item ativo do menu |
| `secondary` | `#1E3A5F` | Botões secundários, bordas fortes, conectores do chaveamento |
| `tertiary` | `#E5C76B` | Texto em destaque sobre fundo escuro, vencedor |
| `alternate` | `#14243A` | Superfícies elevadas (header da tabela, chips) |
| `primaryBackground` | `#0B0B0D` | Fundo das páginas |
| `secondaryBackground` | `#12151A` | Cards, sidebar, modais |
| `primaryText` | `#FFFFFF` | Texto principal |
| `secondaryText` | `#A8A8A8` | Texto de apoio, legendas |
| `accent1` (custom) `muted` | `#6B7280` | Desabilitado, placeholders, perdedor |
| `success` | `#22A06B` | Vitória, convite ativo |
| `warning` | `#E5C76B` | Pendências |
| `error` | `#E5484D` | Erros, cartão vermelho |
| `info` | `#3B82F6` | Informações neutras |
| `border` (custom) | `#1F2937` | Bordas discretas de cards e inputs |

Cores fixas de domínio: cartão amarelo `#F5C518`, cartão vermelho `#E5484D`, ao vivo = pulso dourado.

## 2. Tipografia

| Estilo | Fonte | Tamanho / peso | Uso |
|---|---|---|---|
| Display Large | **Oswald** | 44 / 600, letter-spacing 1.5, caixa alta | Hero do portal, nome do campeão |
| Headline Medium | Oswald | 28 / 600, caixa alta | Título de página |
| Title Large | **Inter** | 20 / 600 | Título de card |
| Title Small | Inter | 15 / 600 | Cabeçalho de tabela, nome de time em card |
| Body Medium | Inter | 14 / 400 | Texto corrido |
| Label Medium | Inter | 12 / 600, letter-spacing 1.2, caixa alta | Badges, overline ("QUARTAS DE FINAL") |
| Placar | **Oswald** | 40 / 700, `tabularFigures` | `MatchScore` |

Oswald dá o tom de placar esportivo; Inter garante leitura em tabelas no celular.

## 3. Espaçamento, raio, elevação

- Grade de 4 px. Padding de card 16 (mobile) / 20 (desktop). Gap entre cards 16.
- Raio: 10 (cards, inputs, botões), 999 (badges, avatares).
- Sem sombras pesadas: cards usam borda `1px border`; destaque usa borda `primary` + glow `primary @ 25%, blur 18`.
- Breakpoints FlutterFlow: **mobile < 768**, **tablet 768–1199**, **desktop ≥ 1200**.

## 4. Componentes (FlutterFlow → Components)

Todos recebem dados por parâmetro (nunca fazem query própria, exceto quando indicado), para serem reutilizáveis no admin, capitão, jogador e portal.

| Componente | Parâmetros | Especificação |
|---|---|---|
| **KOTSidebar** | `activeRoute` String, `role` String, `profileName`, `avatarUrl` | Largura 264, fundo `secondaryBackground`. Topo: logo 40px + "KINGS OF THE COURT" (Label, dourado). Itens: ícone + texto; ativo com barra dourada 3px à esquerda e fundo `alternate`. Itens filtrados por `role` (ver Guia). Rodapé: avatar, nome, papel, botão Sair. Em mobile vira `Drawer`. |
| **KOTHeader** | `title`, `subtitle?`, `actions?` (widget builder), `showTournamentSwitcher` bool | Altura 72. Título Headline, subtítulo prata. À direita: seletor de edição (dropdown) + ações. Mobile: ícone de menu à esquerda. |
| **StatCard** | `label`, `value`, `icon`, `trend?`, `highlight` bool | Card 16px padding; ícone em círculo `alternate`; valor Oswald 32. `highlight` = borda dourada. |
| **TeamLogo** | `logoUrl`, `teamName`, `size` | Use o custom widget `KOTTeamLogo` (fallback com iniciais). |
| **TeamCard** | `team` (Row teams), `subtitle?`, `onTap` | Escudo 56 + nome + abreviação + status badge. |
| **MatchCard** | `match` (Row v_matches), `compact` bool, `onTap` | Overline: fase • data/hora • quadra. Linha casa (escudo, nome, placar) e fora. Vencedor em dourado, perdedor em `muted`. `MatchStatusBadge` no canto. TBD mostra `home_source` em itálico. |
| **MatchScore** | `home`, `away`, `homePens?`, `awayPens?`, `status` | Placar grande; pênaltis entre parênteses; "–" quando nulo. |
| **MatchStatusBadge** | `status` | scheduled = "AGENDADO" prata contorno; live = "AO VIVO" dourado com ponto pulsante; paused = "INTERVALO/PAUSADO" âmbar; completed = "ENCERRADO" verde; postponed = "ADIADO" cinza; cancelled = "CANCELADO" vermelho. |
| **StandingsTable** | `rows` (List v_standings), `groupName?`, `qualifyCount` int, `compact` bool | Colunas: Pos, Escudo, Time, J, V, E, D, GP, GC, SG, Pts. Mobile (`compact`): Pos, Escudo, Time, J, SG, Pts. Linhas de classificação com marcador dourado à esquerda. Líder com fundo `alternate`. Forma (últimos 5) como bolinhas V/E/D no desktop. |
| **BracketNode** | `match` | Usado internamente pelo custom widget `KOTBracketView`. |
| **PlayerCard** | `player` (Row v_player_stats), `showStats` bool | Foto 48 (fallback iniciais), número da camisa em Oswald dourado, nome, posição, gols/cartões. |
| **AnnouncementCard** | `announcement` | Barra lateral colorida por categoria (horário = dourado, regulamento = azul, final = dourado claro). Título, data relativa, conteúdo (3 linhas + "ver mais"). |
| **ConfirmDialog** | `title`, `message`, `confirmLabel`, `destructive` bool, `requireReason` bool | Modal 420px. `requireReason` mostra TextField obrigatório (mín. 5 caracteres) — usado em reabrir jogo, cancelar sorteio, remover jogador. Retorna o motivo. |
| **EmptyState** | `icon`, `title`, `message`, `actionLabel?` | Centralizado, ícone 48 prata, CTA opcional. |
| **LoadingState** | `lines` int | Skeleton (shimmer `#12151A` → `#1A1F27`). |
| **ErrorState** | `message`, `onRetry` | Ícone de alerta, mensagem, botão "Tentar novamente". |
| **ToastMessage** | — | Use *Show Snack Bar* com fundo `secondaryBackground`, borda colorida por tipo (success/error/info), 4s. Mensagens vêm de `kotRpc` (`error` já em português). |
| **Pagination** | `page`, `pageSize`, `total`, `onChange` | "Anterior / 1 2 3 / Próxima". Use `range()` nas queries Supabase. |

### Botões

| Variante | Estilo |
|---|---|
| Primary | Fundo `#C9A227`, texto `#0B0B0D` 600, altura 44 (mobile 48), raio 10 |
| Secondary | Fundo transparente, borda `#1E3A5F`, texto branco |
| Ghost | Sem borda, texto prata, hover `alternate` |
| Destructive | Fundo `#E5484D`, texto branco — sempre via `ConfirmDialog` |

### Inputs e dropdowns
Fundo `#0F1216`, borda `#1F2937`, foco `#C9A227` 1.5px, label acima (Label Medium prata), erro abaixo em `error`. Altura 48.

## 5. Ícones (Material Symbols)

Dashboard `space_dashboard` · Campeonatos `emoji_events` · Times `shield` · Jogadores `groups` · Capitães `military_tech` · Participantes `badge` · Sorteio `casino` · Jogos `sports_soccer` · Resultados `scoreboard` · Classificação `leaderboard` · Chaveamento `account_tree` · Artilharia `sports` · Estatísticas `insights` · Avisos `campaign` · Histórico `history` · Configurações `settings` · Regulamento `gavel`.

## 6. Movimento

- Transições de página: fade 200 ms.
- Placar ao vivo: ao mudar, `AnimatedSwitcher` com slide vertical 250 ms.
- Badge AO VIVO: pulso de opacidade 1.2 s.
- Sorteio: custom widget `KOTDrawReveal` (bolinha a bolinha, 1,4 s por passo, botão "Revelar tudo").
