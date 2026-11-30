# KINGS OF THE COURT

**THE BATTLE FOR THE CROWN** — plataforma de gestão de campeonatos de futebol: painel administrativo, operação de jogos ao vivo, área do capitão, área individual do jogador e portal público. Multi-edição, segura por padrão e em tempo real.

**Stack:** FlutterFlow (web responsivo / PWA) · Supabase (PostgreSQL, Auth, Storage, Realtime, RLS, Edge Functions)

## O que está neste repositório

```
supabase/
  migrations/            schema, RLS, motor do campeonato, operações de jogo, acessos, views, storage, realtime
  functions/             Edge Function send-invitation (convites individuais)
  tests/                 suíte que roda num Postgres local que imita o Supabase (fluxos + segurança)
  seed.sql               dados de desenvolvimento (Edição 1 com 10 times)
  config.toml            configuração da Supabase CLI
flutterflow/
  DESIGN_SYSTEM.md       cores, tipografia, componentes
  GUIA_FLUTTERFLOW.md    páginas por papel, queries, ações, realtime, responsividade
  custom_code/           widgets (chaveamento, animação do sorteio, escudo) e actions (RPC, realtime, upload)
docs/
  ARQUITETURA.md         arquitetura, modelo de dados, matriz de permissões, regras
  API_RPC.md             todas as RPCs com parâmetros
  DEPLOY.md              implantação passo a passo + checklist da Edição 1
```

## Funcionalidades do backend

- **Edições independentes**: campeonatos com formato, configurações e regulamento próprios; sem limite fixo de times.
- **Formatos**: mata-mata (com preliminar e entrada direta automática para qualquer nº de times), pontos corridos (turno ou turno e returno), fase de grupos, grupos + mata-mata, disputa de 3º lugar opcional.
- **Sorteio transparente**: aleatório no servidor, gravado com autor e horário, sequência para animação, confirmação, publicação, cancelamento só com motivo; resultado nunca pode ser editado.
- **Calendário automático**: duração, intervalo, intervalo entre jogos, descanso mínimo, várias quadras, janela diária, dependência entre fases.
- **Jogo ao vivo**: status, gols (inclusive pênalti e contra), cartões, placar automático, finalização com validação, pênaltis/W.O./sorteio, avanço automático no chaveamento, campeão/vice/artilheiro automáticos.
- **Reabertura controlada**: só admin, com motivo; operador solicita e admin aprova; dados derivados recalculados.
- **Classificação** com critérios de desempate configuráveis (incluindo confronto direto e sorteio registrado).
- **Acesso individual**: cada participante recebe convite para a própria conta; capitão vê o status de acesso do elenco.
- **Auditoria imutável** de resultados, reaberturas, sorteios, cancelamentos, horários, elencos, capitães e papéis.
- **Realtime** em jogos, eventos, classificação, sorteios e avisos (respeitando RLS).

## Testes

```bash
supabase/tests/run_local.sh
```
Cobre: sorteio de 10 times com 6 entradas diretas, chaveamento, calendário (sem conflito de quadra, descanso, janela diária), gols/cartões, pênaltis, reabertura, campeão, pontos corridos com desempate por confronto direto e por sorteio, grupos + mata-mata com 3º lugar, cancelamento de sorteio — e a segurança: capitão e jogador não alteram resultados, classificação, sorteio ou papel; ninguém vê dados privados de outro time; operador não reabre jogo; auditoria não pode ser apagada nem pelo admin; público não vê dados pessoais.

## Começar

Veja [docs/DEPLOY.md](docs/DEPLOY.md) e depois [flutterflow/GUIA_FLUTTERFLOW.md](flutterflow/GUIA_FLUTTERFLOW.md).

Fora do escopo inicial (futuras versões): chat, rede social/feed, streaming, fantasy, mercado de jogadores, apostas, apps nativos separados, integração complexa com WhatsApp.
