# personad mobile + native host prototypes

This folder holds the **unwired prototype** for running `personad` inside the
Snya mobile apps and exposing native device tools (HealthKit, Health Connect).
Nothing here is in the Android/iOS build yet; the desktop Flutter path and the
Go daemon are wired and already work.

The pieces on either side of the wire:

- **LightBeam**
  - `pkg/personadmobile` — gomobile entry point (`Start`, `Stop`,
    `StatusJSON`, `RuntimeJSON`, `RegisterProvider`, `UnregisterProvider`).
  - `internal/personad/providers.go` — loopback HTTP provider bridge; native
    providers register tools and the daemon advertises them like built-in
    tools (and sends `DeviceToolsChanged` on the attach stream).
  - `scripts/build-personad-mobile.sh` — builds `personadmobile.aar` (Android)
    or `Personadmobile.xcframework` (iOS).
- **Snya**
  - `lib/personad/personad_platform.dart` — `snya/personad` method channel
    client; `probePersonad()` asks it for `runtime` on Android/iOS.
  - `lib/personad/personad_launcher.dart` — desktop binary discovery/start and
    `personad service install` wrapper.
  - `platform/personad/android/` and `platform/personad/ios/` — Kotlin/Swift
    host prototypes, loopback health providers, manifest/plist snippets.

## Provider protocol (implemented by the daemon)

A provider is a loopback HTTP server owned by the native host. The daemon
restricts registrations to loopback (`localhost`, `127.0.0.1`, `::1`).

`GET /manifest` (header `Authorization: Bearer <token>` if a token was given):

```json
{
  "name": "healthkit",
  "tools": [
    {
      "name": "health_steps",
      "title": "HealthKit steps",
      "description": "Total step count ...",
      "parameters": {"type": "object", "properties": {"hours": {"type": "integer"}}},
      "category": "health",
      "requires_approval": true,
      "max_timeout_seconds": 30
    }
  ]
}
```

`POST /invoke`:

```json
// request
{"tool_name": "health_steps", "arguments": {"hours": 24}}
// response
{"status": "completed", "result": {"hours": 24, "steps": 5123}}
// failure
{"status": "failed", "error": "HealthKit permission not granted"}
```

Registration happens either in `runtime.json`'s `providers` array at daemon
startup (desktop/dev) or at runtime via the binding:

```text
Personadmobile.registerProvider(name, url, token)   // native -> Go
POST /v1/providers {"name","url","token"}           // same, over loopback UI API
GET  /v1/providers
DELETE /v1/providers/{name}
```

The daemon fetches `/manifest`, validates names and JSON schemas, merges the
tools into the device manifest, and sends `DeviceToolsChanged` to Persona.
Provider tools are request/response only; streaming provider tools are
rejected for now (`"streaming": true` returns an error at registration).

## Android integration steps

1. Build the binding from LightBeam:
   ```sh
   scripts/build-personad-mobile.sh android ../Snya/android/app/libs
   ```
   Copy `platform/personad/android/*.kt` into
   `android/app/src/main/kotlin/dev/solsynth/pet/personad/`.
2. Apply `build.gradle.snippet.kts` (AAR + Health Connect + coroutines) and
   `AndroidManifest.snippet.xml` (foreground service, `FOREGROUND_SERVICE_DATA_SYNC`,
   `POST_NOTIFICATIONS`, `health.READ_STEPS`, `health.READ_SLEEP`).
3. Replace `MainActivity.kt` wiring with `MainActivity.snippet.kt` so Flutter's
   `snya/personad` channel reaches `PersonadBridge`. The channel calls
   `PersonadService.start(context)`; the service owns the Go runtime so the UI
   can be swiped away while the foreground notification stays.
4. Health Connect onboarding (missing): add an activity using
   `PermissionController.createRequestPermissionResultContract()` requesting
   the two read permissions, and show it before the first `health_*` tool call.
   The provider currently returns a clear "permission not granted" failure.
5. Ask for `POST_NOTIFICATIONS` at runtime on Android 13+; otherwise the
   foreground notification is hidden and the service is easier to kill.
6. The Health Connect client version in the snippet (`1.1.0-alpha07`) is a
   placeholder; check the current stable/alpha before release and align the
   Kotlin API calls (`aggregate`, `ReadRecordsRequest`) if needed.
7. Optional persistence: add a `BOOT_COMPLETED` receiver that starts
   `PersonadService` only when config is paired, and request battery
   optimization exemption in onboarding. Do not assume it survives OEM task
   killers.
8. For wake-from-background tool calls, add FCM: server sends a data message,
   the app wakes the service/attach stream briefly. Reconnect logic already
   reattaches and sends current tools.

## iOS integration steps

1. Build the framework from LightBeam on macOS:
   ```sh
   scripts/build-personad-mobile.sh ios ../Snya/ios/Frameworks
   ```
   Add `Personadmobile.xcframework` to the Runner target (Embed & Sign).
2. Add `PersonadBinding.swift`, `PersonadHost.swift` and
   `HealthKitProvider.swift` to the Runner target. Check the generated
   `Personadmobile.h` and adjust the symbol names in `PersonadBinding.swift` if
   gomobile named the functions differently.
3. Enable the **HealthKit** capability on Runner; merge
   `ios/Runner.entitlements.snippet.xml` and `ios/Info.plist.snippet.xml`.
4. Wire the `snya/personad` channel in `AppDelegate.swift` as in
   `AppDelegate.snippet.swift`.
5. Add HealthKit onboarding that calls
   `HealthKitProvider.requestAuthorization` (or expose a method on the channel)
   after explaining what steps/sleep data is read. HealthKit does not reveal
   read permission status, so empty query results are not proof of denial.
6. iOS has **no always-on daemon**: the process suspends when the UI leaves the
   foreground. Plan for:
   - active-only device tools while the app is open,
   - `HKObserverQuery` + background delivery for health sync,
   - `BGTaskScheduler`/APNs silent push for short wakeups that start
     `PersonadHost.shared.start()`, register, flush queued tool calls, and stop,
   - queued tool calls on Persona failing with "device not connected" when the
     app is unreachable (already implemented server-side).
7. Local notification prompts for approvals (optional) so the user can answer
   a device approval without opening Snya.

## Desktop service wiring (already implemented)

- `personad service install [--config PATH]` creates and starts:
  - Linux: `~/.config/systemd/user/personad.service` (`systemctl --user`);
    headless users should run `loginctl enable-linger $USER`.
  - macOS: `~/Library/LaunchAgents/dev.solsynth.personad.plist`
    (`launchctl bootstrap gui/$UID`).
  - Windows: logon scheduled task via `schtasks`.
- `personad service uninstall` removes it.
- Snya → Settings → Local daemon has **Start daemon** (detached `personad run`
  if the binary is on PATH / `PERSONAD_BIN`) and **Install background service**.
  Starting the daemon manually does not make it restart after reboot; service
  install is the persistent option.

## Open work to finish

- [ ] Wire Android/iOS prototypes into the Xcode/Gradle builds and CI.
- [ ] Health Connect permission onboarding activity + HealthKit onboarding flow.
- [ ] Verify generated gomobile binding names and error signatures
      (`PersonadBinding.swift`, `PersonadNative.kt`).
- [ ] Mobile config bootstrap: first-run server URL/gRPC entry from Snya
      (today the card PATCHes `/v1/config` after the daemon starts; defaults
      point at localhost).
- [ ] Pairing from mobile UI without a Solar session: approve the daemon's code
      with the signed-in account, then refresh the probe.
- [ ] Provider streaming (NDJSON/SSE) if a native tool needs live output
      (e.g. long HealthKit export); request/response is enough for current
      health tools.
- [ ] Approval UX on mobile: push/local notification when a device tool parks
      for approval, deep-link into Snya.
- [ ] Pairing rate limiting, per-tool enablement toggles per device, scoped
      device tokens (revoke/rotate in settings).
- [ ] Multi-instance Persona: replace the in-process device hub map with
      NATS/Redis presence + request routing so a run on any replica reaches the
      instance holding the stream.
- [ ] Tool manifest diffing: `DeviceToolsChanged` currently resends the whole
      list; Persona replaces stored tools on update (verify UI/tool caches).
- [ ] Move Snya MCP client and JS/QuickJS script plugins onto `personad` so
      they keep running when the Flutter UI exits (today they are UI-hosted).
- [ ] Artifact/file upload from device tools to Persona storage instead of
      inline JSON limits.
- [ ] Daemon auto-update + signed mobile binaries; `gomobile` bindings need
      matching Go/NDK/Xcode versions in CI.
- [ ] Integration tests for provider registration, ToolsChanged, mobile host
      lifecycle, and the new service installers (none were added in the
      prototype pass).

## Known prototype limits

- Native host files are intentionally outside the compiled source sets, so
  the existing Flutter builds still work. Copy them in when integrating.
- Health provider query code is written against current Health Connect /
  HealthKit APIs but has not been compiled or tested; expect API/version
  adjustments.
- The loopback HTTP servers are minimal (single request, `Content-Length`
  only, no chunked bodies) and meant for local app-to-daemon calls.
- iOS background delivery and APNs wakeups are described, not implemented.
- No tests were run or added for this prototype pass, per request.
