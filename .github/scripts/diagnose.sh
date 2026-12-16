#!/usr/bin/env bash
# Read-only health check of the production project.
# Prints ONLY counts, statuses, slugs and error messages — never names,
# e-mails, phones or other personal data (Actions logs of a public repo
# are public).
set -uo pipefail
: "${REF:?}" "${SUPABASE_ACCESS_TOKEN:?}"
API="https://api.supabase.com/v1/projects/$REF"
H=(-H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H "Content-Type: application/json")

sql() {   # $1 = label, $2 = SQL (last statement's rows are printed)
  local out
  out=$(curl -s "${H[@]}" -X POST "$API/database/query" -d "$(jq -n --arg q "$2" '{query: $q}')")
  echo "== $1"; echo "$out" | jq -c '.' 2>/dev/null | cut -c1-3000 || echo "$out" | cut -c1-3000
}

KEYS=$(curl -s "${H[@]}" "$API/api-keys")
ANON=$(echo "$KEYS" | jq -r '.[] | select(.name=="anon") | .api_key')
SERVICE=$(echo "$KEYS" | jq -r '.[] | select(.name=="service_role") | .api_key')
echo "::add-mask::$SERVICE"
BASE="https://$REF.supabase.co/rest/v1"

rest() {  # $1 = label, $2 = key, $3 = path?query  → status, error code/message or row count
  local body code
  body=$(curl -s -w '\n%{http_code}' -H "apikey: $2" -H "Authorization: Bearer $2" "$BASE/$3")
  code=$(echo "$body" | tail -1); body=$(echo "$body" | sed '$d')
  if [ "$code" -ge 300 ]; then
    echo "FAIL $code  $1  $(echo "$body" | jq -c '{code, message, hint, details}' 2>/dev/null | cut -c1-400)"
  else
    echo "ok   $code  $1  rows=$(echo "$body" | jq 'if type=="array" then length else 1 end' 2>/dev/null)"
  fi
}

echo "################ DATABASE OVERVIEW ################"
sql "migrations applied" "select string_agg(version, ' ' order by version) from supabase_migrations.schema_migrations"
sql "tournaments" "select json_agg(json_build_object('slug', slug, 'edition', edition, 'status', status, 'published', is_published, 'format', format,
  'teams_by_status', (select json_object_agg(s, n) from (select status s, count(*) n from public.teams x where x.tournament_id = t.id group by status) z),
  'draws', (select json_object_agg(s, n) from (select status s, count(*) n from public.draws d where d.tournament_id = t.id group by status) z),
  'matches', (select count(*) from public.matches m where m.tournament_id = t.id),
  'rosters', (select count(*) from public.team_rosters r where r.tournament_id = t.id),
  'payments', (select count(*) from public.team_payments p where p.tournament_id = t.id),
  'acceptances', (select count(*) from public.rule_acceptances a where a.tournament_id = t.id),
  'registration_open', settings #>> '{registration,open}')) from public.tournaments t"
sql "profiles by role" "select json_object_agg(role, n) from (select role, count(*) n from public.profiles group by role) z"
sql "storage objects by bucket" "select json_object_agg(bucket_id, n) from (select bucket_id, count(*) n from storage.objects group by bucket_id) z"
sql "storage policies for receipts" "select json_agg(policyname order by policyname) from pg_policies where schemaname = 'storage' and policyname like 'kotc_receipts%'"
sql "teams without captain" "select count(*) from public.teams t where not exists (select 1 from public.team_captains c where c.team_id = t.id)"
sql "auth users vs profiles" "select json_build_object('auth_users', (select count(*) from auth.users), 'profiles', (select count(*) from public.profiles))"

echo "################ AS ADMIN (RLS) ################"
ADMIN_SQL_PREFIX="begin; select set_config('request.jwt.claims', (select json_build_object('sub', id, 'role', 'authenticated')::text from public.profiles where role = 'admin' order by created_at limit 1), true); set local role authenticated;"
for q in \
  "select count(*) as teams_visible_to_admin from public.teams" \
  "select count(*) as rosters_visible from public.team_rosters" \
  "select count(*) as payments_visible from public.team_payments" \
  "select count(*) as acceptances_visible from public.rule_acceptances" \
  "select count(*) as v_matches from public.v_matches" \
  "select count(*) as v_standings from public.v_standings" \
  "select count(*) as v_player_stats from public.v_player_stats" \
  "select count(*) as v_team_stats from public.v_team_stats" \
  "select count(*) as v_tournament_stats from public.v_tournament_stats" \
  "select count(*) as v_admin_dashboard from public.v_admin_dashboard" \
  "select count(*) as v_top_assists from public.v_top_assists" \
  "select public.get_my_context() is not null as ctx_ok" \
  "select count(*) as participants_rpc from public.teams t, lateral public.get_team_participants(t.id) p" ; do
  sql "admin: ${q:0:60}" "$ADMIN_SQL_PREFIX $q"
done

echo "################ REST QUERIES USED BY THE SCREENS (service role: checks syntax/embeds) ################"
TID=$(curl -s "${H[@]}" -X POST "$API/database/query" -d '{"query":"select id from public.tournaments order by edition desc, created_at desc limit 1"}' | jq -r '.[0].id')
SLUG=$(curl -s "${H[@]}" -X POST "$API/database/query" -d '{"query":"select slug from public.tournaments order by edition desc, created_at desc limit 1"}' | jq -r '.[0].slug')
TEAM=$(curl -s "${H[@]}" -X POST "$API/database/query" -d '{"query":"select id from public.teams order by registered_at desc limit 1"}' | jq -r '.[0].id // empty')
echo "latest tournament: $SLUG"
rest "registrations: teams+private+captains" "$SERVICE" "teams?select=*,team_private(contact_email,contact_phone),team_captains(profile_id,profiles(full_name))&tournament_id=eq.$TID&order=registered_at"
rest "registrations: payments"                "$SERVICE" "team_payments?select=*&tournament_id=eq.$TID"
rest "registrations: rosters"                 "$SERVICE" "team_rosters?select=team_id&tournament_id=eq.$TID&status=neq.removed"
rest "registrations: acceptances"             "$SERVICE" "rule_acceptances?select=*&tournament_id=eq.$TID"
rest "teams admin: teams+captains"            "$SERVICE" "teams?select=*,team_captains(profile_id,is_primary)&tournament_id=eq.$TID&order=name"
rest "participants: team+tournament settings" "$SERVICE" "teams?select=*,tournaments!teams_tournament_id_fkey(settings)&id=eq.$TEAM"
rest "captain area: team+tournament"          "$SERVICE" "teams?select=*,tournaments!teams_tournament_id_fkey(name,edition)&id=eq.$TEAM"
rest "requests: roster changes"               "$SERVICE" "roster_change_requests?select=*,teams(name),players(full_name)&limit=5"
rest "requests: reopen"                       "$SERVICE" "match_reopen_requests?select=*,matches(match_number,tournament_id)&limit=5"
rest "audit"                                  "$SERVICE" "audit_logs?select=*,profiles:actor_id(full_name)&limit=5"
rest "public: tournaments (anon)"             "$ANON"    "tournaments?select=*&order=edition.desc"
rest "public: teams (anon)"                   "$ANON"    "teams?select=*&tournament_id=eq.$TID"
rest "public: v_matches (anon)"               "$ANON"    "v_matches?select=*&tournament_id=eq.$TID"
rest "public: v_tournament_stats (anon)"      "$ANON"    "v_tournament_stats?select=*&tournament_id=eq.$TID"
rest "public: draws published (anon)"         "$ANON"    "draws?select=id&tournament_id=eq.$TID&status=eq.published"
for fn in get_registration_info get_terms; do
  code=$(curl -s -o /tmp/r.json -w '%{http_code}' -X POST -H "apikey: $ANON" -H "Authorization: Bearer $ANON" -H "Content-Type: application/json" \
         "$BASE/rpc/$fn" -d "$(jq -n --arg s "$SLUG" '{p_slug: $s}')")
  echo "rpc  $code  $fn  $(jq -c 'if type=="object" and has("message") then {code, message} else (keys? // "ok") end' /tmp/r.json 2>/dev/null | cut -c1-300)"
done
echo "################ END ################"

echo "################ STORAGE WRITE CHECK (rolled back) ################"
sql "storage.objects policies" "select json_agg(json_build_object('name', policyname, 'cmd', cmd, 'roles', roles, 'using', left(qual, 300), 'check', left(with_check, 300)) order by policyname) from pg_policies where schemaname = 'storage' and tablename = 'objects'"
sql "storage.objects RLS + owner" "select json_build_object('rls', relrowsecurity, 'force', relforcerowsecurity, 'owner', pg_get_userbyid(relowner)) from pg_class where oid = 'storage.objects'::regclass"
sql "storage.objects triggers" "select json_agg(tgname) from pg_trigger where tgrelid = 'storage.objects'::regclass and not tgisinternal"
sql "admin predicates" "begin; select set_config('request.jwt.claims', (select json_build_object('sub', id, 'role', 'authenticated')::text from public.profiles where role = 'admin' order by created_at limit 1), true); set local role authenticated;
  select json_build_object('uid_set', auth.uid() is not null, 'is_admin', private.is_admin(),
    'team_visible', exists (select 1 from public.teams t where t.id = (select id from public.teams order by registered_at limit 1)),
    'foldername', storage.foldername((select id::text from public.teams order by registered_at limit 1) || '/crest-1.png'),
    'try_uuid_ok', private.try_uuid((storage.foldername((select id::text from public.teams order by registered_at limit 1) || '/crest-1.png'))[1]) is not null)"
sql "admin insert into team-logos (rolled back)" "do \$\$
declare v_team uuid := (select id from public.teams order by registered_at limit 1);
begin
  perform set_config('request.jwt.claims', (select json_build_object('sub', id, 'role', 'authenticated')::text from public.profiles where role = 'admin' order by created_at limit 1), true);
  execute 'set local role authenticated';
  insert into storage.objects (bucket_id, name, owner, metadata) values ('team-logos', v_team || '/diag-check.png', auth.uid(), '{}'::jsonb);
  raise exception 'DIAG_INSERT_OK (rolled back)';
end \$\$"
