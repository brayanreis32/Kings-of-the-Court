-- Development seed (applied by `supabase db reset` locally). Not for production.
insert into public.app_settings (key, value, is_public) values
  ('branding', '{"name": "KINGS OF THE COURT", "slogan": "THE BATTLE FOR THE CROWN", "logo_path": "flutterflow/assets/kotc-logo.png",
                 "colors": {"black": "#0B0B0D", "black2": "#12151A", "navy": "#14243A", "blue": "#1E3A5F",
                            "gold": "#C9A227", "gold_light": "#E5C76B", "silver": "#A8A8A8", "white": "#FFFFFF", "gray": "#6B7280"}}', true),
  ('active_tournament_slug', '"kotc-edition-1"', true)
on conflict (key) do nothing;

insert into public.tournaments (name, slug, edition, description, venue, start_date, end_date, max_teams, format, status,
                                is_published, rules)
values ('Kings of the Court — Edition 1', 'kotc-edition-1', 1, 'A primeira edição do Kings of the Court.',
        'Arena Central', current_date + 30, current_date + 31, 10, 'knockout', 'registration', true,
        jsonb_build_object('content',
'# Regulamento — Kings of the Court

## 1. Formato
Mata-mata com fase preliminar. As equipes com entrada direta começam nas quartas de final.

## 2. Partidas
- Duração: 2 tempos de 10 minutos, intervalo de 5 minutos.
- Empate no mata-mata: disputa de pênaltis (3 cobranças + alternadas).

## 3. Cartões
- 2 cartões amarelos acumulados: suspensão automática no jogo seguinte.
- Cartão vermelho: suspensão de 1 jogo.

## 4. W.O.
Ausência após 10 minutos do horário: derrota por 3 x 0.

## 5. Elenco
Máximo de 12 atletas por equipe. Cada atleta só pode defender uma equipe por edição.'))
on conflict (slug) do nothing;

insert into public.teams (tournament_id, name, short_name, status)
select t.id, x.name, x.short, 'confirmed'
from public.tournaments t,
     (values ('Black Lions', 'BLI'), ('Golden Eagles', 'GEA'), ('Navy Sharks', 'NSH'), ('Silver Wolves', 'SWO'),
             ('Iron Bulls', 'IBU'), ('Night Falcons', 'NFA'), ('Royal Panthers', 'RPA'), ('Storm Riders', 'STR'),
             ('Crown Titans', 'CTI'), ('Thunder FC', 'THU')) x(name, short)
where t.slug = 'kotc-edition-1'
on conflict do nothing;
