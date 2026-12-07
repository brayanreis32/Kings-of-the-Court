-- =====================================================================
-- KINGS OF THE COURT — 1500 NO ROSTER LIMIT BY DEFAULT
-- Teams can register as many players as they want. The per-tournament
-- limit stays available (settings.max_players_per_team); empty = no limit.
-- Existing tournaments drop the limit.
-- =====================================================================

update public.tournaments set settings = settings - 'max_players_per_team'
 where settings ? 'max_players_per_team';

create or replace function public.get_registration_info(p_slug text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'tournament_id', t.id, 'name', t.name, 'edition', t.edition, 'slug', t.slug, 'venue', t.venue,
    'start_date', t.start_date, 'end_date', t.end_date, 'logo_url', t.logo_url, 'format', t.format,
    'modality', t.settings ->> 'modality',
    'registration_fee', t.registration_fee,
    'prize_amount', t.settings -> 'prize_amount',
    'open', coalesce((t.settings #>> '{registration,open}')::boolean, false) and t.status in ('draft', 'registration', 'ready'),
    'zelle', t.settings #>> '{registration,zelle}',
    'zelle_name', t.settings #>> '{registration,zelle_name}',
    'min_deposit_percent', coalesce((t.settings #>> '{registration,min_deposit_percent}')::numeric, 25),
    'instructions', t.settings #>> '{registration,instructions}',
    'max_players', nullif((t.settings ->> 'max_players_per_team')::int, 0),   -- null = no limit
    'min_players', coalesce((t.settings ->> 'min_players_per_team')::int, 1),
    'spots_available', (select count(*) from public.teams x where x.tournament_id = t.id
                        and x.status not in ('withdrawn', 'disqualified')) < t.max_teams,
    'teams_revealed', private.teams_revealed(t.id))
  from public.tournaments t where t.slug = lower(p_slug)
$$;

revoke execute on function public.get_registration_info(text) from public;
grant execute on function public.get_registration_info(text) to anon, authenticated, service_role;
