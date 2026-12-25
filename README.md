# KINGS OF THE COURT

**THE BATTLE FOR THE CROWN.** Plataforma de gestão de campeonatos de futebol. Tem portal público, painel administrativo, operação de jogos ao vivo, área do capitão e área individual de cada jogador. Suporta várias edições e atualiza tudo em tempo real.

**Onde roda:** só **Supabase** (banco, login, arquivos, tempo real, função de convites) e **GitHub** (código + telas no GitHub Pages).

```
web/                     web app React + TypeScript (responsivo, instalável como PWA)
  src/pages/public       portal: início, jogos, classificação, chaveamento, artilharia, times, estatísticas, regulamento, campeão, histórico, sorteio
  src/pages/admin        dashboard, campeonatos, times/escudos, participantes, sorteio, jogos/calendário, lançamento ao vivo, avisos, solicitações, usuários, auditoria
  src/pages/team         área do capitão e do jogador
  src/styles.css         design system (preto, azul-marinho, dourado, prata)
supabase/
  migrations/            schema, RLS, motor do campeonato, operações de jogo, acessos, views, storage, realtime
  functions/             send-invitation (convite individual por e-mail)
  tests/                 testes do banco num Postgres local que imita o Supabase
.github/workflows/       deploy-web (GitHub Pages) e deploy-supabase (migrações + função)
docs/                    ARQUITETURA, API_RPC, DEPLOY, brand/ (logo)
```

## Como colocar no ar

Veja [docs/DEPLOY.md](docs/DEPLOY.md).

## O que o sistema faz

- **Edições independentes**: formato, regras e regulamento por edição, sem limite fixo de times.
- **Formatos**: mata-mata (preliminar e entrada direta automáticas para qualquer número de times), pontos corridos, grupos, grupos + mata-mata, disputa de 3º lugar.
- **Sorteio transparente**: feito no servidor e animado bolinha a bolinha. Fica gravado com autor e horário, passa por confirmação e publicação, e só pode ser cancelado com motivo.
- **Calendário automático** com várias quadras, descanso mínimo e janela diária.
- **Transmissão com cara de TV** (OBS/vMix + YouTube): placar, gol animado, patrocinadores, intervalo comercial, enquete e chat. Veja [docs/TRANSMISSAO.md](docs/TRANSMISSAO.md).
- **Jogo ao vivo pelo celular**: gols, cartões, pênaltis e W.O. Avanço automático no chaveamento e campeão, vice e artilheiro automáticos.
- **Reabertura controlada**: só administrador, com motivo. O operador solicita.
- **Classificação** com desempate configurável, incluindo confronto direto e sorteio registrado.
- **Acesso individual**: convite por e-mail para cada participante; o capitão vê quem já ativou.
- **Auditoria imutável** e **segurança no banco (RLS)**. Nenhuma regra depende só da tela.

## Testes

```bash
supabase/tests/run_local.sh
```
