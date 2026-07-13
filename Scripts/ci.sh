#!/usr/bin/env bash
# The gate: package logic, then the app shell, then zero warnings in our own code.
# Run it before every push — it is the same check CI runs.
set -euo pipefail

cd "$(dirname "$0")/.."

SIMULATOR="${SIMULATOR:-iPhone 17 Pro Max}"
BUILD_LOG="$(mktemp -t mymind-build)"

echo "==> Package tests (reducers, API seam — no simulator)"
swift test

echo "==> App shell build (${SIMULATOR})"
# The OpenAPI generator is a build-tool plugin; Xcode wants it trusted interactively,
# which a non-interactive gate cannot do.
flowdeck build \
  --workspace MyMind.xcodeproj \
  --scheme MyMind \
  --simulator "${SIMULATOR}" \
  --show-warnings \
  --xcodebuild-options='-skipPackagePluginValidation' 2>&1 | tee "${BUILD_LOG}"

echo "==> Zero-warnings gate"
# Scoped to first-party code on purpose: swift-openapi-generator emits three
# `public import` warnings into its own generated Types.swift that we cannot fix
# without editing generated output. Warnings in Sources/ or App/ are ours, and fail.
if grep -E '⚠.*(Sources|App)/' "${BUILD_LOG}"; then
  echo "✗ warnings in first-party code" >&2
  exit 1
fi

echo "==> Fixture corpus"
./Scripts/seed-test-data.sh

echo "==> Storefront journeys (${SIMULATOR})"
# Booted explicitly: a cold simulator that xcodebuild boots for itself is the flakiest
# minute of any iOS gate.
flowdeck simulator boot "${SIMULATOR}" >/dev/null

flowdeck test \
  --workspace MyMind.xcodeproj \
  --scheme MyMind \
  --simulator "${SIMULATOR}" \
  --xcodebuild-options='-skipPackagePluginValidation'

echo "✓ green"
