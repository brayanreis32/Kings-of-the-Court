# Implantação

## 1. Projeto Supabase

1. Crie um projeto em supabase.com (região mais próxima dos usuários, ex.: São Paulo `sa-east-1`).
2. Instale a CLI e vincule: `supabase login` → `supabase link --project-ref <ref>`.
3. Aplique as migrações: `supabase db push` (aplica `supabase/migrations/*` em ordem).
4. **Não** rode `supabase/seed.sql` em produção (é só para desenvolvimento local).

## 2. Primeiro administrador

1. Authentication → Users → **Invite user** com o seu e-mail (ou *Add user*).
2. SQL Editor:
   ```sql
   update public.profiles set role = 'admin' where email = 'seu-email@dominio.com';
   ```
   (Só funciona pelo SQL Editor/service role. Pelo app, ninguém altera o próprio papel.)
3. A partir daí, novos admins/operadores são convidados pelo app (`create_staff_invitation` + `send-invitation`).

## 3. Authentication

- **Providers → Email**: habilitado; *Confirm email* ligado.
- **Sign ups**: desligue *Allow new users to sign up* — contas são criadas apenas por convite.
- **URL Configuration**: *Site URL* = URL do app publicado; *Redirect URLs* = `https://<app>/activate`, `https://<app>/reset-password`.
- **Email Templates** (Invite / Reset password): personalize com a identidade (fundo `#0B0B0D`, botão `#C9A227`, assunto "Seu acesso ao Kings of the Court"). Configure SMTP próprio (Resend, SES, etc.) para volume real — o SMTP padrão do Supabase tem limite baixo.

## 4. Edge Function

```bash
supabase secrets set SITE_URL=https://<seu-app> ALLOWED_ORIGIN=https://<seu-app>
supabase functions deploy send-invitation
```
`SUPABASE_URL`, `SUPABASE_ANON_KEY` e `SUPABASE_SERVICE_ROLE_KEY` já são injetadas pelo Supabase. A service role **nunca** vai para o FlutterFlow.

## 5. Realtime e Storage

Criados pelas migrações (publicação `supabase_realtime` e os 5 buckets com limites de tamanho/tipo). Confira em Database → Replication que as tabelas `matches`, `match_events`, `standings`, `draws`, `announcements`, `teams`, `team_rosters`, `tournaments`, `tournament_awards` estão listadas.

## 6. FlutterFlow

Siga [`flutterflow/GUIA_FLUTTERFLOW.md`](../flutterflow/GUIA_FLUTTERFLOW.md). Publique em **Web Publishing** (domínio próprio opcional) com PWA habilitado.

## 7. Checklist antes da Edição 1

- [ ] `supabase/tests/run_local.sh` passa (roda localmente, sem tocar no projeto real)
- [ ] Admin criado; sign-up público desligado; SMTP configurado
- [ ] Campeonato criado com `settings` revisados (duração, quadras, pontuação, desempates, limite de elenco)
- [ ] 10 times com escudo; capitães convidados; elencos com e-mail para cada jogador
- [ ] Sorteio feito → conferido na animação → confirmado → publicado
- [ ] Calendário gerado e ajustado manualmente se necessário
- [ ] Operador testou um jogo-treino em um campeonato de teste (não publicado)
- [ ] Portal público aberto em celular sem login

## Testes locais

```bash
supabase/tests/run_local.sh          # cria um Postgres 16 temporário que imita o Supabase e roda tudo
WITH_SEED=1 supabase/tests/run_local.sh   # só valida o seed
```
Requer PostgreSQL 16 instalado (`/usr/lib/postgresql/16/bin` ou `PGBIN=...`).
