#!/usr/bin/env bash
# Edition 1 operations through the Management API.
#   inspect (default): team names/status (public info), draws, matches, schedule settings.
#   EDITION1_APPLY=true: also runs .github/scripts/edition1_apply.sql (one atomic DO block).
# Never prints e-mails, phones, payment data or the full settings (it has the Zelle).
set -uo pipefail
: "${REF:?}" "${SUPABASE_ACCESS_TOKEN:?}"
API="https://api.supabase.com/v1/projects/$REF"
H=(-H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H "Content-Type: application/json")
sql() { local out; out=$(curl -s "${H[@]}" -X POST "$API/database/query" -d "$(jq -n --arg q "$2" '{query: $q}')")
  echo "== $1"; echo "$out" | jq '.' 2>/dev/null | cut -c1-4000 || echo "$out" | cut -c1-4000; }
T="(select id from public.tournaments where slug = 'kotc-edition-1')"
show() {
  sql "edition 1" "select status, is_published, format, max_teams, start_date,
    settings #> '{groups}' groups, settings #> '{knockout}' knockout, settings #> '{stage_timing}' stage_timing,
    settings -> 'tiebreakers' tiebreakers, settings ->> 'timezone' tz, settings ->> 'modality' modality,
    settings ->> 'match_duration_minutes' dur, settings ->> 'half_time_minutes' ht, settings ->> 'halves' halves,
    settings ->> 'break_between_matches_minutes' brk, settings ->> 'min_rest_minutes' rest,
    settings ->> 'daily_start_time' day_start, settings ->> 'daily_end_time' day_end, settings ->> 'courts' courts
    from public.tournaments where id = $T"
  sql "teams" "select name, status, group_name from public.teams where tournament_id = $T order by name"
  sql "draws" "select status, draw_type, performed_at, draw_data ->> 'manual' manual from public.draws where tournament_id = $T order by performed_at"
  sql "matches" "select m.match_number n, m.stage, m.group_name g, h.name home, a.name away,
    to_char(m.scheduled_at at time zone 'America/New_York', 'HH12:MI AM') at_ny, m.status
    from public.matches m left join public.teams h on h.id = m.home_team_id left join public.teams a on a.id = m.away_team_id
    where m.tournament_id = $T order by m.match_number"
  sql "recent activity (last 25)" "select to_char(a.created_at at time zone 'America/New_York', 'MM-DD HH24:MI:SS') at_ny, a.actor_role, a.action, a.entity_type,
    (select match_number from public.matches m where m.id = a.entity_id) game, left(a.reason, 60) reason
    from public.audit_logs a order by a.created_at desc limit 25"
  sql "admin logins" "select p.role, p.is_active, to_char(u.last_sign_in_at at time zone 'America/New_York', 'MM-DD HH24:MI') last_login
    from public.profiles p join auth.users u on u.id = p.id where p.role in ('admin', 'operator')"
}
show
if [ "${EDITION1_DRYRUN:-false}" = "true" ]; then
  sql "dry run game 2 (rolled back)" "$(cat .github/scripts/dryrun_match.sql)"
fi
if [ "${EDITION1_APPLY:-false}" = "true" ]; then
  echo "################ APPLY ################"
  sql "apply" "$(cat .github/scripts/edition1_apply.sql)"
  show
fi
