#!/usr/bin/env bash
# Edition 1: CLASSE A leaves, BORUSSIA BOSTON takes its place (same team row:
# same group B2, same games and times). Sets the new name, short name and crest.
# Prints only team names / group / counts (public info).
set -euo pipefail
: "${REF:?}" "${SUPABASE_ACCESS_TOKEN:?}"
API="https://api.supabase.com/v1/projects/$REF"
H=(-H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H "Content-Type: application/json")
q() { curl -s "${H[@]}" -X POST "$API/database/query" -d "$(jq -n --arg q "$1" '{query: $q}')"; }
OLD="classe a"; NEW="BORUSSIA BOSTON"; CREST=".github/assets/borussia-boston.png"
T="(select id from public.tournaments where slug = 'kotc-edition-1')"

ID=$(q "select id from public.teams where tournament_id = $T and lower(name) in ('$OLD', lower('$NEW'))" | jq -r 'if length == 1 then .[0].id else empty end')
[ -n "$ID" ] || { echo "::error::team not found exactly once"; exit 1; }

SERVICE=$(curl -s "${H[@]}" "$API/api-keys" | jq -r '.[] | select(.name=="service_role") | .api_key')
echo "::add-mask::$SERVICE"
P="$ID/crest-$(date +%s).png"
code=$(curl -s -o /tmp/up.json -w '%{http_code}' -X POST "https://$REF.supabase.co/storage/v1/object/team-logos/$P" \
  -H "apikey: $SERVICE" -H "Authorization: Bearer $SERVICE" -H "Content-Type: image/png" -H "x-upsert: true" --data-binary "@$CREST")
echo "crest upload: HTTP $code"; [ "$code" -lt 300 ] || { cat /tmp/up.json; exit 1; }
URL="https://$REF.supabase.co/storage/v1/object/public/team-logos/$P"

SHORT=$(q "select s from unnest(array['BOR','BBFC','BOS','BBOS']) s where not exists (select 1 from public.teams where tournament_id = $T and short_name = s and id <> '$ID') limit 1" | jq -r '.[0].s')
OUT=$(q "do \$\$ begin
  perform private.begin_trusted('team replaced: CLASSE A -> BORUSSIA BOSTON');
  update public.teams set name = '$NEW', short_name = '$SHORT', logo_url = '$URL' where id = '$ID';
  perform private.end_trusted();
end \$\$; select name, short_name, group_name, status,
  (select count(*) from public.matches m where m.home_team_id = t.id or m.away_team_id = t.id) games
  from public.teams t where id = '$ID'")
echo "$OUT" | jq .
echo "$OUT" | jq -e '.[0].name == "BORUSSIA BOSTON"' >/dev/null
