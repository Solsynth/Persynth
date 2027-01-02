# AGENTS.md

Snya is a quiet companion app talking through Solar Network and Personality
Core, built natively with Go and IUF (IslandUI) at `../../IUF` using the
`blueprints/iui` packages. The project follows the structure and conventions
of `../SolianNext`.

## Commands

```bash
# Run the native app; -server or SNYA_SERVER overrides the API base URL
go run .

# Format, vet, test
gofmt -w main.go internal locales assets tools
go vet ./...
go test ./... -count=1

# Build to /tmp, never leave binaries in the repo
go build -o /tmp/snya .

# Build the bundled desktop personad helper into resources/<goos>-<goarch>/
# (go generate builds every desktop target; iuf build packages it)
go run ./tools/build-personad host

# Regenerate the localization catalog after editing locales/*.json
cd ../../IUF
go run ./cmd/iuf generate ../SolarNetwork/Snya
```

`go.mod` replaces `src.solsynth.dev/islandui/iuf` with `../../IUF`. When the
port needs a missing framework/blueprint primitive, extend IUF there with
tests (keep `blueprints/iui`, `ui` and `style` green on Linux/Windows too)
rather than copying widgets into this repo.

## Layout

- `main.go` — `-server` / `SNYA_SERVER`, font registration, deep-link hookup
  (`iuf.App.OnOpenURL`), persistence paths and window creation
  (`1060x720`, min `320x500`, hidden inset title bar, Snya background).
- `iuf.json` — app identity (`dev.solsynth.snya`), `snya://` URL scheme and
  i18n catalog (`locales`, source `en`).
- `internal/app/app.go` — thin composition root; aliases `ui.App`, wires the
  network client and OAuth service, and exposes the default persistence paths.
- `internal/app/store/` — non-rendering state: persisted `Preferences`
  (`PreferencesStore`, versioned JSON, serde helpers) and the reasoning
  setting vocabulary. Must not depend on rendering widgets.
- `internal/app/ui/` — the native UI built on `blueprints/iui`/`iuf`.
  - `app.go` — `App` model, auth/session state, routing, notices, modal
    overlays, plugin enablement, resource invalidation tags.
  - `gate.go`, `device_code.go` — sign-in gate, device-code card, 404 page.
  - `conversation_page.go`, `conversation_directory.go` — responsive chat
    shell (wide sidebar / mobile hub), directory with search, groups,
    multi-select, context menus, rename/archive/delete and bubble layout.
  - `chat_controller.go`, `chat_run.go`, `chat_state.go`,
    `chat_bubbles.go`, `composer.go` — chat state machine: durable run
    streaming/reconnect, tool calls (server + client plugins), ask_user /
    approval / continue prompts, attachments (upload pool of 3, drive picker,
    pasted text docs), traces, usage and billing cost hydration, slash
    commands (`/context`, `/compact`, `/shake`, `/fork`).
  - `chat_sheets.go`, `ask_user.go`, `inbox.go`, `overlays.go` — run
    settings, context diagnostics, ask_user form, inbox sheet, global
    confirm/ask/AI-authorization/lightbox/update overlays.
  - `settings.go`, `settings_general.go`, `settings_general_cards.go`,
    `settings_catalog.go`, `settings_knowledge.go`, `settings_billing.go`,
    `settings_credentials.go`, `settings_providers.go` — the six settings
    tabs and their sheets: account/personad/MCP/plugins/notifications,
    agents + model catalog, knowledge bases + search/sources/sync,
    billing/ledger/spend charts, credentials + local agent setup,
    BYOK/custom providers.
  - `theme.go`, `widgets.go`, `avatars.go`, `locale.go`, `async.go`,
    `updates.go` — Snya palette, shared cards/rows, drive-backed avatars and
    image client, i18n helpers (`loc`/`locf`), `asyncVal[T]` resources with
    tag invalidation, update-check sheet.
- `internal/network/` — typed API client with injectable `http.Client`:
  auth (PKCE through IUF's native ASWebAuthenticationSession module on
  macOS/iOS with browser/deep-link fallback, plus device flow, session stores), clients for agents,
  conversations/runs (SSE event parser + reconnect), billing/ledger,
  credentials, providers/BYOK, knowledge, drive uploads, inbox/notifications,
  OAuth/connectors, search, tool-approval and personalization preferences.
- `internal/plugins/` — plugin registry and `load_skill` tool, script plugins
  running in moejs (`agent_tools.register_tool`), MCP Streamable HTTP client,
  manager, token store (keychain with 0600 file fallback) and MCP config
  import.
- `internal/personad/` — bundled daemon discovery (iuf.PathResources then
  PATH), runtime.json probe, pair/config patch, desktop auto-start and
  install helpers.
- `tools/build-personad/` — builds personad from the sibling LightBeam
  checkout into `resources/<goos>-<goarch>/` (gitignored); `iuf dev`/`iuf build`
  ship those platform resources and sign them with the app.
- `assets/` — embedded fonts, app icon and agent sprites.
- `locales/` — flat ICU catalogs (`en.json`, `zh-Hans.json`) and the
  generated `catalog_gen.go`.

## Architecture & conventions

- **Views run once.** State lives in `ui.Signal`s. Build static trees with
  `ui.Show`/`ui.DynamicOn` for branch/section switches and `ui.Dynamic` only
  where the whole block should be rebuilt on signal changes. Never read a
  text field's bound signal synchronously inside a large `Dynamic`: that
  rebuilds the field and loses focus/caret (split the reactive button/status
  into its own `Dynamic`).
- **Watches fire once with the initial value.** `ui.Watch` calls `apply` once
  at creation. UI side effects (saves, reloads, writes) use `watchChange`
  (`widgets.go`), which ignores that first call. Do not write signals during
  view construction; put async results through `App.post`.
- **Resources** use `asyncVal[T]`/`newSharedAsync`: generation-counted
  fetches, cancellation on cleanup, reload on `App.invalidate(tag)`. Shared
  tags include `agents`, `conversations`, `conversation_groups`, `inbox`,
  `models`, `knowledge_bases`, `knowledge_sources`, `billing`, `spend`,
  `credentials`, `providers`, `plugins`, `oauth`, `approval`, `search`,
  `notification_prefs`, `personalization`, `connectors`, `memories`.
  `newAsync(nil, ...)` binds cleanup to the current view owner (modal/tab).
- **i18n**: use `loc(key)` / `locf(key, args)` (via `locales.Catalog.Say`).
  Add new keys to both `locales/en.json` and `locales/zh-Hans.json`, then
  regenerate with the IUF CLI. `locales/catalog_gen.go` is generated.
- **Overlays**: `App.overlays` order matters; generic confirm/ask/status
  overlays are mounted after sheets so prompts from inside a sheet appear
  above it. Modal sheets use `iui.SheetScaffold`; put persistent actions in
  `SheetScaffoldOptions.Footer` so they stay reachable while the body
  scrolls.
- **Theming**: Snya's palette lives in `internal/app/ui/theme.go` and is
  applied with `applySnyaTheme` (pins `iui` tokens and markdown theme for
  light/dark). Prefer those tokens over raw hex.
- **Network**: no cgo. All API calls go through `*network.Client`; the client
  injects the bearer token, refreshes once on 401 (and calls
  `AuthService.MarkSignedOut` if that fails), and falls back from a paired
  personad proxy to the direct cloud endpoint. Base URL comes from
  `Client.Server` (`DriveBaseURL = Server + "/drive"`).
- **Auth**: gate is the front door. `internal/network.AuthService` handles
  PKCE (`snya://oauth/callback` on macOS/iOS/Android; loopback on
  Linux/Windows) and device flow. `iuf.App.OnOpenURL` feeds deep links to
  `App.HandleOpenURL`. Sessions persist via keychain with an `0600` file
  fallback (`EnableSessionPersistence`). `OnAuthExpired` drops the session and
  routes back to the gate.
- **Chat runs** are async (`stream:false`) then tailed from
  `/persona/conversations/:id/runs/:runId/events` with `after` /
  `Last-Event-ID` reconnect; terminal events are `run.completed`,
  `run.failed`, `run.canceled`. Client tools execute locally with a 60s
  timeout and submit their results plus newly offered tools/overrides.
- **Personad**: bundled as `personad` in the app resources on desktop
  (`iuf.PathResources`, also `resources/<goos>-<goarch>/` under `go run .`);
  `ensurePersonadChecked`/`refreshPersonad` probe and, on desktop, launch the
  bundled binary through `personad.EnsureLocal` and wait for `runtime.json`.
  `PERSONAD_CONFIG_DIR` or the platform Application Support/XDG/APPDATA
  location holds `runtime.json`. A paired daemon proxies `/persona` through its
  base URL/token; a probe failure falls back direct.
- **Knowledge source uploads** use `Multipart` `POST /drive/files/upload/direct`
  (see `network.UploadAttachment`) before creating a knowledge source.
- **Billing amounts** are decimal strings; format with `formatAmount`
  (`<0.01` kept visible, `formatFixed2` rounds half-up from its thousandth
  slice) and `localizeCurrency` (`points`→Bits, `golds`→Golds).

## Testing

- Tests live beside their package. **Never hit the real network in tests**:
  inject `http.RoundTripper` / `fakeAuth` / in-memory stores. UI tests use
  `ui.NewTesterWith` and pump until text appears; set
  `PERSONAD_CONFIG_DIR` to a temp dir, point `PERSONAD_BIN` at a missing path
  so no daemon is launched, and point `ScriptHost` at a temp plugin folder so
  machine state never leaks in.
- `internal/network`: SSE parser/events, client auth-refresh/proxy fallback,
  API error decoding, model/usage parsers, PKCE auth, session stores.
- `internal/plugins`: MCP config import, manager probing + on-demand plugin
  resolution/`load_skill`, moejs script tool registration/invocation and
  quarantine of broken scripts.
- `internal/app/ui`: gate sign-in, streaming chat reply + composer persistence,
  tool trace display, pending ask_user answer submission, all settings tabs
  and key sheets (agents/memories, knowledge detail/search/sources/sheets,
  credentials/local agent setup, providers) and a guard that opening settings
  does not write preferences.

## Repo-hygiene

- Do not commit build artifacts; `build/` and Go artifacts are ignored.
- Update `locales/en.json` + `zh-Hans.json` and regenerate when adding copy.
- Changes to IUF belong in `../../IUF` with tests; cross-check Linux/Windows
  builds when touching IUF UI code.
