# Colocar no ar (Supabase + GitHub)

Tudo roda em dois lugares:

- **Supabase**: banco de dados, login, arquivos (escudos/fotos), tempo real e a função de convites.
- **GitHub**: o código e as telas, publicadas pelo GitHub Pages.

## 1. Criar o projeto no Supabase

1. supabase.com/dashboard → **New project** → nome `kings-of-the-court`, região **South America (São Paulo)**. Anote a senha do banco.
2. Anote o **Project ref**: o código depois de `/project/` na URL do painel.
3. Crie um token em **supabase.com/dashboard/account/tokens** (Generate new token) e copie.

## 2. Cadastrar no GitHub (uma vez)

Repositório → **Settings → Secrets and variables → Actions**:

| Aba | Nome | Valor |
|---|---|---|
| Secrets | `SUPABASE_ACCESS_TOKEN` | o token do passo 1.3 |
| Secrets | `SUPABASE_DB_PASSWORD` | a senha do banco |
| Variables | `SUPABASE_PROJECT_REF` | o Project ref |
| Variables | `ADMIN_EMAIL` | e-mail do primeiro administrador |

E em **Settings → Pages → Source**: **GitHub Actions**.

> GitHub Pages em repositório **privado** exige GitHub Pro. No plano gratuito, deixe o repositório **público** (Settings → General → Danger Zone → Change visibility). O código não contém senhas: elas ficam nos *Secrets*.

## 3. Rodar

**Actions → Deploy Supabase backend → Run workflow.** Em um clique ele:
1. cria as tabelas, a segurança, as regras do campeonato, o Storage e o Realtime;
2. publica a função de convites;
3. configura o login (só por convite, redirecionando para o site);
4. convida o `ADMIN_EMAIL` e o torna administrador;
5. publica o site no GitHub Pages: `https://<usuario>.github.io/<repositorio>/`.

O administrador recebe o e-mail "Seu acesso ao Kings of the Court", cria a senha e entra. Depois disso, cada alteração em `web/` na `main` republica o site sozinha.

## 4. E-mails em volume (recomendado antes da Edição 1)

O e-mail padrão do Supabase envia poucas mensagens por hora. Para convidar todos os jogadores, configure um SMTP próprio em **Authentication → Emails → SMTP Settings**.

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
