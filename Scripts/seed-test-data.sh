#!/usr/bin/env bash
# The fixture corpus the storefront journeys assert on.
#
# It speaks only the public `/v1` contract — no database access, no fixtures baked into
# the client — so a seeded backend is a backend the app could have produced itself.
#
# Idempotent: cards are keyed by title, so running it twice leaves exactly one of each.
# Reset a drifted simulator by re-running it, not by remembering what the last run did.
set -euo pipefail

BASE_URL="${MYMIND_API_BASE_URL:-http://localhost:3001}"
# Must match UITests/Fixture.swift.
EMAIL="${MYMIND_TEST_EMAIL:-storefront@mymind.test}"
PASSWORD="${MYMIND_TEST_PASSWORD:-storefront-fixture}"

curl -sf -m 5 "${BASE_URL}/health" >/dev/null ||
  { echo "✗ no mymind-api at ${BASE_URL}" >&2; exit 1; }

api() { # api METHOD PATH [BODY]
  curl -s -X "$1" "${BASE_URL}$2" \
    -H "authorization: Bearer ${TOKEN:-}" \
    -H 'content-type: application/json' \
    ${3:+-d "$3"}
}

credentials="{\"email\":\"${EMAIL}\",\"password\":\"${PASSWORD}\"}"
TOKEN=""
# Sign in first: the fixture user usually exists, and sign-up-if-absent is what makes a
# fresh machine work without a manual step.
TOKEN=$(api POST /v1/auth/signin "$credentials" | jq -r '.token // empty')
if [[ -z "$TOKEN" ]]; then
  TOKEN=$(api POST /v1/auth/signup "$credentials" | jq -r '.token // empty')
fi
[[ -n "$TOKEN" ]] || { echo "✗ could not obtain a session for ${EMAIL}" >&2; exit 1; }

# One title-keyed index of everything the fixture user has, in any view, so we can tell
# "not seeded yet" from "seeded and already archived".
index() { # index VIEW -> "<title>\t<id>" lines
  api GET "/v1/cards/?view=$1&limit=200" | jq -r '.cards[] | [.title // "", .id] | @tsv'
}
id_in() { # id_in VIEW TITLE -> prints id, empty if absent
  awk -F'\t' -v t="$2" '$1 == t { print $2; exit }' <<<"$(index "$1")"
}

ensure_card() { # ensure_card TITLE TYPE TAGS_JSON BODY_JSON -> prints id
  local title=$1 type=$2 tags=$3 extra=$4 id
  for view in active archived deleted; do
    id=$(id_in "$view" "$title")
    [[ -n "$id" ]] && { printf '%s' "$id"; return; }
  done

  id=$(api POST /v1/cards/ \
    "$(jq -cn --arg t "$title" --arg ty "$type" --argjson e "$extra" '$e + {title: $t, type: $ty}')" |
    jq -r '.id // .card.id // empty')
  [[ -n "$id" ]] || { echo "✗ could not create '${title}'" >&2; exit 1; }

  # Tags are not a create-time field in the contract; they arrive by update.
  api PATCH "/v1/cards/${id}" "$(jq -cn --argjson tags "$tags" '{tags: $tags}')" >/dev/null
  printf '%s' "$id"
}

echo "==> Seeding ${EMAIL} at ${BASE_URL}"

# Across types and tags, so feed, search and graph journeys each have something true to
# assert. Titles are the keys — keep them stable; the journeys quote them.
ensure_card "Fixture note"      note    '["fixture","thought"]' '{"content":"A plain thought the fixture user had."}' >/dev/null
ensure_card "Fixture article"   article '["fixture","reading"]' '{"url":"https://example.com/fixture-article","content":"An article the fixture user saved."}' >/dev/null
ensure_card "Fixture video"     video   '["fixture","watching"]' '{"url":"https://example.com/fixture-video"}' >/dev/null
ensure_card "Fixture image"     image   '["fixture","looking"]' '{"image_url":"https://example.com/fixture-image.png"}' >/dev/null
ensure_card "Fixture product"   product '["fixture","wanting"]' '{"url":"https://example.com/fixture-product"}' >/dev/null

# One of each lifecycle state, so the archive/trash journey has a starting corpus that
# does not depend on what a previous run happened to leave behind.
archived=$(ensure_card "Fixture archived note" note '["fixture","archived"]' '{"content":"Already archived."}')
[[ -n "$(id_in active "Fixture archived note")" ]] &&
  api POST "/v1/cards/${archived}/archive" >/dev/null

trashed=$(ensure_card "Fixture trashed note" note '["fixture","trashed"]' '{"content":"Already trashed."}')
[[ -n "$(id_in deleted "Fixture trashed note")" ]] ||
  api DELETE "/v1/cards/${trashed}" >/dev/null

printf '✓ seeded: %s active, %s archived, %s trashed\n' \
  "$(api GET '/v1/cards/?view=active&limit=200' | jq '.total')" \
  "$(api GET '/v1/cards/?view=archived&limit=200' | jq '.total')" \
  "$(api GET '/v1/cards/?view=deleted&limit=200' | jq '.total')"
