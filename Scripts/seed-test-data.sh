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

# `url` and `image_url` are create-time only: PATCH takes title, content, tags and metadata
# and nothing else. So a card whose immutable fields no longer match what this script says
# cannot be updated into shape — it has to be replaced.
immutables_match() { # immutables_match ID BODY_JSON
  local have want
  have=$(api GET "/v1/cards/$1" | jq -cS '{url: (.url // null), image_url: (.image_url // null)}')
  want=$(jq -cnS --argjson e "$2" '{url: ($e.url // null), image_url: ($e.image_url // null)}')
  [[ "$have" == "$want" ]]
}

ensure_card() { # ensure_card TITLE TYPE TAGS_JSON BODY_JSON -> prints id
  local title=$1 type=$2 tags=$3 extra=$4 id=""
  for view in active archived deleted; do
    id=$(id_in "$view" "$title")
    [[ -n "$id" ]] && break
  done

  # Converge, every run — do not merely create-if-absent. A card that already existed under
  # this title otherwise keeps whatever body the *first* version of this script gave it,
  # which is how a corpus quietly stops being the fixture it claims to be. (It is how five
  # cards sat here with no photographs while the script above swore they had them.)
  if [[ -n "$id" ]] && ! immutables_match "$id" "$extra"; then
    # Soft-delete is all the API offers. The superseded card goes to the trash, out of the
    # feed's way, and the fresh one below takes its title — lookups search active first.
    api DELETE "/v1/cards/${id}" >/dev/null
    id=""
  fi

  if [[ -z "$id" ]]; then
    id=$(api POST /v1/cards/ \
      "$(jq -cn --arg t "$title" --arg ty "$type" --argjson e "$extra" '$e + {title: $t, type: $ty}')" |
      jq -r '.id // .card.id // empty')
    [[ -n "$id" ]] || { echo "✗ could not create '${title}'" >&2; exit 1; }
  else
    # Found, but not necessarily where it belongs. A journey that archives a card and dies before
    # restoring it leaves that card on another shelf forever, and a run that merely *found* it
    # there would quietly hand the next journey a feed with a card missing from it. Every card
    # this script names is an active card; the two that are not say so for themselves below.
    api POST "/v1/cards/${id}/restore" >/dev/null
  fi

  # Tags are not a create-time field in the contract; they arrive by update.
  api PATCH "/v1/cards/${id}" \
    "$(jq -cn --argjson tags "$tags" --argjson e "$extra" '($e | del(.url, .image_url)) + {tags: $tags}')" >/dev/null
  printf '%s' "$id"
}

echo "==> Seeding ${EMAIL} at ${BASE_URL}"

# Across types and tags, so feed, search and graph journeys each have something true to
# assert. Titles are the keys — keep them stable; the journeys quote them.
#
# The image cards carry real photographs, at sizes far larger than any cell, because a
# fixture whose images are all 404s cannot tell you whether the image pipeline downsamples,
# caches or prefetches anything. No journey asserts on these pixels, so a bad day at
# picsum.photos leaves the gate green — it only makes the seeded mind duller.
ensure_card "Fixture note"      note    '["fixture","thought"]' '{"content":"A plain thought the fixture user had."}' >/dev/null
ensure_card "Fixture article"   article '["fixture","reading"]' '{"url":"https://example.com/fixture-article","content":"An article the fixture user saved.","image_url":"https://picsum.photos/seed/article/1200/800"}' >/dev/null
ensure_card "Fixture video"     video   '["fixture","watching"]' '{"url":"https://example.com/fixture-video","image_url":"https://picsum.photos/seed/video/1600/900"}' >/dev/null
ensure_card "Fixture image"     image   '["fixture","looking"]' '{"image_url":"https://picsum.photos/seed/image/1200/1600"}' >/dev/null
ensure_card "Fixture product"   product '["fixture","wanting"]' '{"url":"https://example.com/fixture-product","image_url":"https://picsum.photos/seed/product/1000/1000"}' >/dev/null

# A card whose image is gone. Links rot and a saved card outlives the picture it was saved
# with, so this is a state the real feed will be in — and the one place to see that it shows
# an honest placeholder rather than shimmering forever.
ensure_card "Fixture rotted image" image '["fixture","looking"]' '{"image_url":"https://example.com/gone.png"}' >/dev/null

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
