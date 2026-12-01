# Colocar no ar (Supabase + GitHub)

Tudo roda em dois lugares:

- **Supabase**: banco de dados, login, arquivos (escudos/fotos), tempo real e a função de convites.
- **GitHub**: o código e as telas, publicadas pelo GitHub Pages.

## 1. Criar o projeto no Supabase

1. supabase.com/dashboard → **New project** → nome `kings-of-the-court`, região **South America (São Paulo)**. Guarde a senha do banco.
2. Anote o **Project ref**: o código depois de `/project/` na URL do painel.
3. Em **Project Settings → API**, anote a **Project URL** e a chave **anon public**.

## 2. Configurar o GitHub (uma vez)

Em **Settings → Secrets and variables → Actions** do repositório:

| Tipo | Nome | Valor |
|---|---|---|
| Secret | `SUPABASE_ACCESS_TOKEN` | token pessoal: supabase.com/dashboard/account/tokens |
| Secret | `SUPABASE_DB_PASSWORD` | senha do banco do passo 1 |
| Variable | `SUPABASE_PROJECT_REF` | o Project ref |
| Variable | `SITE_URL` | `https://<seu-usuario>.github.io/<nome-do-repositorio>/` |
| Variable | `VITE_SUPABASE_URL` | `https://<project-ref>.supabase.co` |
| Variable | `VITE_SUPABASE_ANON_KEY` | a chave anon public (é pública por natureza; os dados são protegidos pelo RLS) |

Em **Settings → Pages**, escolha **Source: GitHub Actions**.

> GitHub Pages em repositório **privado** exige GitHub Pro/Team. No plano gratuito, o repositório precisa ser **público**. O código não contém senhas nem chaves secretas.

## 3. Implantar o backend

**Actions → Deploy Supabase backend → Run workflow.** Aplica as migrações (tabelas, segurança, regras, Storage, Realtime) e publica a função `send-invitation`.

## 4. Publicar as telas

O workflow **Deploy web app (GitHub Pages)** roda sozinho a cada alteração em `web/` na branch `main` (ou manualmente em Actions). O endereço fica em `SITE_URL`.

## 5. Login e e-mails (painel do Supabase → Authentication)

- **Sign In / Providers → Email**: ligado. **Allow new users to sign up**: **desligado**. Contas só por convite.
- **URL Configuration**: *Site URL* = o `SITE_URL`; em *Redirect URLs* adicione o mesmo endereço.
- **Emails → SMTP** (recomendado para o campeonato real): o SMTP padrão do Supabase envia poucos e-mails por hora. Para dezenas de convites, configure um SMTP próprio.
- **Email Templates → Invite user**: assunto "Seu acesso ao Kings of the Court"; o link do template já leva para o app, onde o jogador cria a senha.

## 6. Primeiro administrador

1. Authentication → Users → **Invite user** com o e-mail do administrador.
2. SQL Editor:
   ```sql
   update public.profiles set role = 'admin' where email = 'email-do-admin@exemplo.com';
   ```
3. O administrador abre o e-mail, cria a senha e entra. Novos organizadores são convidados pelo próprio app (Usuários → Convidar organizador).

## Desenvolvimento local

```bash
cd web && cp .env.example .env.local   # preencha URL e anon key
npm install && npm run dev
supabase/tests/run_local.sh            # testes do banco (Postgres 16 local)
```

## Checklist antes da Edição 1

- [ ] Admin criado; cadastro público desligado; SMTP configurado
- [ ] Campeonato com configurações revisadas (duração, quadras, pontuação, desempates, limite de elenco) e regulamento
- [ ] Times com escudo; capitães convidados; elencos com e-mail de cada jogador
- [ ] Sorteio feito → conferido na animação → confirmado → publicado
- [ ] Calendário gerado e ajustado
- [ ] Jogo-treino num campeonato de teste não publicado, operado pelo celular
- [ ] Portal aberto no celular sem login
