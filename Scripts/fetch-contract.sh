#!/usr/bin/env bash
# Refresh the vendored OpenAPI contract from a running `mymind-api`.
#
#   ./Scripts/fetch-contract.sh                       # local dev backend
#   MYMIND_API_BASE_URL=https://api.example.com ./Scripts/fetch-contract.sh
#
# The document is vendored (not fetched at build time) so the build is hermetic and
# a contract change shows up as a reviewable diff rather than a silent drift.
set -euo pipefail

BASE_URL="${MYMIND_API_BASE_URL:-http://localhost:3001}"
DEST="$(dirname "$0")/../Sources/MyMindAPI/openapi.json"

echo "fetching contract from ${BASE_URL}/openapi/json"
curl -fsS "${BASE_URL}/openapi/json" -o "$DEST"

# The backend must serve a document a generator can actually consume. Fail loudly
# here rather than discovering it as a silently-amputated model later.
if grep -q '"nullable"' "$DEST"; then
  echo "error: contract contains the 3.0 'nullable' keyword — nullable fields will be dropped from generated models" >&2
  exit 1
fi
if grep -qE '"\$ref":"[^#]' "$DEST"; then
  echo "error: contract contains a bare \$ref — a compliant parser cannot resolve it" >&2
  exit 1
fi

echo "ok: $(wc -c < "$DEST" | tr -d ' ') bytes"
