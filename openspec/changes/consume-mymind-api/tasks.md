# Tasks

## 1. Contract codegen
- [ ] 1.1 Add apple/swift-openapi-generator + swift-openapi-urlsession deps
- [ ] 1.2 Fetch `mymind-api` OpenAPI doc (`GET /openapi/json`) into the repo
- [ ] 1.3 Wire the generator plugin so `Codable` models + the client build from the doc
- [ ] 1.4 `MYMIND_API_BASE_URL` configuration seam (local self-host vs cloud)

## 2. Auth
- [ ] 2.1 Sign-in flow obtaining a Surreal JWT from the backend
- [ ] 2.2 Secure on-device token storage (Keychain)
- [ ] 2.3 Bearer middleware: inject `Authorization: Bearer <jwt>` on every `/v1` request
- [ ] 2.4 401 handling: surface re-auth, never fall back to unauthenticated access

## 3. Data surface (via generated client)
- [ ] 3.1 cards: list / get / create / patch / delete / archive / restore
- [ ] 3.2 search (`GET /v1/search?q=`)
- [ ] 3.3 graph (`GET /v1/graph`)

## 4. Verify
- [ ] 4.1 `swift build` clean with generated sources
- [ ] 4.2 Smoke: sign in → create → list → search → graph against a running `mymind-api`
- [ ] 4.3 Confirm no database credentials or bespoke backend exist in the repo
