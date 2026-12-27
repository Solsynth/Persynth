# Releasing Snya

Two workflows live in `.github/workflows`:

| Workflow | Trigger | What it does |
| --- | --- | --- |
| `analyze.yml` | pull requests | `flutter pub get`, code generation, `flutter analyze lib` |
| `build.yml` | any tag push, or manual dispatch | builds Windows, Linux and Android, deploys the web build to Cloudflare Pages, and uploads the desktop/mobile artifacts to Solsynth Express |

`build.yml` also accepts a manual run with a `platform` choice (`all`, `windows`,
`linux`, `android`, `web`) for building a single platform without touching the
distribution. A manual run records the newest existing tag as the distribution
version, so it fails before uploading while the repository has no tags.

## Cutting a release

1. Bump `version:` in `pubspec.yaml` (`<semver>+<build number>`). The Windows
   installer and the Android APKs read the version from there.
2. Commit, then push a tag:

   ```bash
   git tag 1.0.0+4
   git push origin 1.0.0+4
   ```

   The tag name is the version recorded in the distribution, and the update
   check compares an installed build against it, so it has to be the same
   string `pubspec.yaml` reports — `<semver>+<build number>`, no `v` prefix.
3. Wait for the five jobs (`build-windows`, `build-linux`, `build-android`,
   `deploy-web`, `upload-to-distribution`). Artifacts also stay downloadable
   from the run.
4. Review the draft release in the Solsynth Express console and publish it.
   Uploading never publishes on its own.

## Artifacts

| Platform | Artifact |
| --- | --- |
| Windows | `windows-x86_64-setup.exe` (Inno Setup, from `setup.iss`) |
| Linux | `Snya-x86_64.AppImage` (from `buildtools/build-appimage.sh`) |
| Android | `app-arm64-v8a-release.apk`, `app-armeabi-v7a-release.apk`, `app-x86_64-release.apk` |
| Web | `build/web` deployed to the `snya` Cloudflare Pages project |

macOS and iOS are archived by Xcode Cloud, not by `build.yml`; their icons come
from the `ios/AppIcon.icon` bundle, which CI does not need.

## Xcode Cloud

Each platform has a workflow that archives its workspace — `ios/Runner.xcworkspace`,
`macos/Runner.xcworkspace` — with the archive action on the default environment.
The `Runner` schemes are shared in both projects, which is what Xcode Cloud picks
up. The workspace and scheme keep Flutter's `Runner` name because Xcode Cloud
stores the container path server-side. Signing, the App Store Connect product records and the bundle identifiers are
configured there and in Xcode, not in this repository.

The post-clone hooks below run first and prepare the checkout:

| Script | Prepares |
| --- | --- |
| `ios/ci_scripts/ci_post_clone.sh` | stable Flutter, Rust, CocoaPods, iOS pods |
| `macos/ci_scripts/ci_post_clone.sh` | stable Flutter, Rust, CocoaPods, macOS pods |

Both follow the same order: clone stable Flutter into `$HOME/flutter`,
`flutter pub get` (with the retry `analyze.yml` and `build.yml` use for the
Socommon git dependencies), install Rust, install CocoaPods,
`pod install --repo-update`, and finally `flutter build <platform> --config-only`.
That last step writes the `xcconfig` files and `Flutter.podspec` the archive's
build phase reads, so Xcode compiles the app once instead of twice.

Both hooks forward `DISTRIBUTION_API_BASE_URL` and `DISTRIBUTION_PRODUCT_ID` from
the workflow's environment variables, matching the `--dart-define`s `build.yml`
passes. **Set both in each workflow's Environment section**: `kDistributionProductId`
has no default, so an archive without them ships with update checks silently
disabled (see [In-app updates](#in-app-updates)).

Rust is required. `super_context_menu` depends on `super_native_extensions`, whose
crate cargokit compiles from the plugin's CocoaPods script phase while Xcode
builds the target — the pod carries the Rust source, not the library. cargokit
prefers prebuilt binaries from the crate's GitHub releases and falls back to a
source build; that fallback finds `rustup` in `$HOME/.cargo/bin` before `PATH` and
installs the target it needs itself, so the hooks install Rust and add
`aarch64-apple-ios`, `aarch64-apple-ios-sim`, `x86_64-apple-ios` (iOS) or both
`apple-darwin` targets (macOS) up front, keeping the archive from reaching for
rustup.rs or GitHub mid-build. The crate ships no `rust-toolchain.toml`, which is
why the targets go on rustup's default `stable` toolchain.

Both hooks track the stable channel, like the other workflows, and are meant for
a disposable Xcode Cloud machine: they clone a Flutter SDK into `$HOME/flutter`
and install CocoaPods, so a developer's checkout keeps using its own toolchain.

## Purpose strings

App Store validation scans the archived binary, not the Dart call sites, and
rejects the upload with `ITMS-90683` when a referenced API has no purpose string
in the bundle's `Info.plist`. A plugin whose sources are shared between the two
Apple platforms is compiled into both, even where the app only calls it on one,
so both plists declare the keys:

| Referenced API | Compiling plugin | Keys in both plists |
| --- | --- | --- |
| Photos | `gal`, reached through `solar_network_foundation`'s drive Save to Gallery (album save, iOS-only at runtime) | `NSPhotoLibraryUsageDescription`, `NSPhotoLibraryAddUsageDescription` |

A Socommon bump can pull a new plugin in underneath the app and reintroduce the
rejection — `gal` arrived with the `solar_network_foundation` ref this document
pins. After one, compare `otool -L` on a fresh `flutter build macos` (the Debug
bundle puts the app's code in `Contents/MacOS/Snya.debug.dylib`) or iOS build
against that table.

## In-app updates

The app asks Solsynth Express whether a newer release exists — on launch, unless
the user has switched that off in settings, and whenever the user asks in the
same section. `lib/shared/app_update.dart` holds the only code that reaches for
the client, and the sheet comes from `solsynth_express`.

The defaults point at the Snya product in the marketplace
(`33146be2-dca9-40d8-85de-d83aa277cc04`, slug `snya`) and the distribution API
base, so a local build checks that product and CI overrides both with the
repository variables. To point a build at another product explicitly:

```bash
flutter run \
  --dart-define=DISTRIBUTION_API_BASE_URL=https://dx.solian.app/api \
  --dart-define=DISTRIBUTION_PRODUCT_ID=<product id>
```

Android installs a downloaded APK itself, which needs the
`REQUEST_INSTALL_PACKAGES` permission and the `FileProvider` in
`android/app/src/main/AndroidManifest.xml`; both are in the manifest, and the
provider's authority is the one the update plugin defaults to.

## Dependencies

The Socommon packages (`island_ui_foundation`, `island_plugin_foundation`,
`solar_network_foundation`, `solsynth_express`) are git dependencies of
`https://src.solsynth.dev/SoSYS/Socommon.git`, each pinned to one `ref`. Keep the
pins on the same revision: pub identifies a git dependency by url + path + ref,
and the packages depend on each other by path inside that checkout, so a
floating HEAD resolves one package from two sources and version solving fails.

`pubspec.lock` is resolved from those git sources, which is what CI checks out.
A local `pubspec_overrides.yaml` pointing the packages at a sibling Socommon
checkout is supported (it is gitignored) but rewrites the lockfile to
`source: path`; restore `pubspec.lock` before committing. The `analyze.yml`
workflow fails any pull request whose lockfile is not what `flutter pub get`
produces from the git dependencies.

## Repository configuration

Settings → Secrets and variables → Actions.

### Variables

| Name | Value |
| --- | --- |
| `DISTRIBUTION_API_BASE_URL` | Solsynth Express API base, including the `/api` prefix (workflow default: `https://dx.solian.app/api`) |
| `DISTRIBUTION_PRODUCT_ID` | Snya's product id in Solsynth Express: `33146be2-dca9-40d8-85de-d83aa277cc04` (workflow default) |

Both are read twice: the upload job publishes the artifacts with them, and each
build job (including the Cloudflare Pages deploy's `flutter build web`) passes
them to `flutter build` as `--dart-define=DISTRIBUTION_API_BASE_URL` /
`--dart-define=DISTRIBUTION_PRODUCT_ID`.
That is what lets the built app check the same product it was published to; see
[In-app updates](#in-app-updates). The workflow falls back to Snya's published
product and API base when the variables are unset.

### Secrets

| Name | Value |
| --- | --- |
| `DISTRIBUTION_UPLOAD_KEY` | Solsynth Express upload key for the Snya product (`33146be2-dca9-40d8-85de-d83aa277cc04`) |
| `ANDROID_KEYSTORE_BASE64` | base64 of the release `.jks` |
| `ANDROID_KEY_ALIAS` | key alias inside the keystore |
| `ANDROID_KEYSTORE_PASSWORD` | keystore password, also used as the key password |
| `CLOUDFLARE_API_TOKEN` | Cloudflare API token with Pages: Edit, for `deploy-web` |
| `CLOUDFLARE_ACCOUNT_ID` | Cloudflare account that owns the `snya` Pages project |

Create the Android entries from an existing release keystore:

```bash
base64 < release.jks | tr -d '\n'   # ANDROID_KEYSTORE_BASE64
keytool -list -v -keystore release.jks   # confirm the alias
```

The Android job writes `android/app/release.jks` and `android/key.properties`
into the workspace; both are gitignored. Without those secrets the job fails at
the `Configure Android signing` step, and a local `flutter build apk --release`
falls back to the debug keys so development builds keep working.

## Android toolchain

`android/settings.gradle.kts` pins AGP `9.1.1` and Kotlin `2.4.0`, and
`android/gradle/wrapper/gradle-wrapper.properties` pins Gradle `9.3.1`;
`android/app/build.gradle.kts` compiles against SDK `37`. The `build-android`
job installs the `android-36` and `android-37.0` platforms, build-tools
`36.0.0`, and the NDK version Flutter requests (`28.2.13676358` at the time of
writing). `android/build.gradle.kts` forces every plugin module to compile
against SDK `37` and Java 17 and aligns Kotlin's JVM target, because AGP 9
otherwise defaults a module that sets none to Java 11 while plugins such as
`flutter_js` still pin Kotlin 1.8.

Cargokit predates Gradle 9 and AGP 9: `irondash_engine_context` and
`super_native_extensions` each embed a copy of cargokit's `gradle/plugin.gradle`
that calls `Project.exec` (removed in Gradle 9) and parses the compile SDK from
`android-37` by substring. After `flutter pub get`, the Android job runs
`buildtools/patch-android-gradle-cfg.sh`, which rewrites those cached scripts to
use `ExecOperations` and the numeric SDK, raises plugin `compileSdk` floors to
`37`, and swaps `proguard-android.txt` for `proguard-android-optimize.txt` as
AGP 9 requires. The script only touches the pub cache, so it has to run again
whenever that cache is fresh.

## Windows build

`windows/CMakeLists.txt` defines
`_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS` before adding the Flutter
and plugin subdirectories. `flutter_inappwebview_windows` still includes
`<experimental/coroutine>`, which the Visual Studio 18 / MSVC 14.52 toolchain on
`windows-latest` rejects with C2338 / STL1011 unless that compatibility macro is
set.

`build-windows` also moves `PUB_CACHE` to `D:\pub-cache`. `Get-Item` without
`-Force` throws `ObjectNotFound` on hidden path segments, and cargokit's
`cargokit/cmake/resolve_symlinks.ps1` walks the plugin path segment by segment
to resolve the symlinks `flutter pub get` leaves in
`windows/flutter/ephemeral/.plugin_symlinks`, so the default cache under
`C:\Users\<user>\AppData` breaks it (irondash/cargokit#119, unmerged as of
super_native_extensions `0.9.1`).
