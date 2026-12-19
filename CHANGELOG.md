# Changelog

## 0.4.2 - 2026-12-20

- iOS: dự án có CSS riêng thì ẩn thanh điều hướng của hệ thống; vuốt từ mép trái để quay lại.

## 0.4.1
- Tables (`SaolaTable`), sideways scrolling and CSS `position: sticky` (SwiftUI, `saolaSticky`); Android tables and sideways scrolling. Needed by the code `saola-compiler` 0.0.11 generates.
- Router and shell fixes for the native apps.
- The Swift package builds with Xcode older than 26.


## 0.4.0
- **Breaking**: the iOS/Android runtimes are renamed so "kit" means only the server crate `saola-kit`: Swift module `SaolaKit` → `SaolaNative`, Kotlin module `saolakit` → `saolanative`, package `dev.saola.kit` → `dev.saola.saolanative` (`dev.saola.native` is refused by Android: `native` is a Java keyword). Code from `saola-compiler` 0.0.8+ (current source) imports the new names; an app's hand-written `SaolaNativeActivity.kt` and `settings.gradle.kts` need the same rename.
- **Breaking**: the Tauri commands moved to the new crate `saola-tauri`; the `tauri` feature is gone and no feature is on by default. The keychain they use is public here as `saola_native::keychain`.
- Rust apps name the dependency `saola-native` (the `saolakit` alias is no longer used); generated desktop code imports `saola_native`.

## 0.3.1
- `App.Native.*` on every native runtime (iOS, macOS, Android, Linux, Windows): notifications, files, image picker and camera, audio record and play, text to speech, clipboard, share, links, contacts, location, biometrics, motion, vibration, torch, keep-awake and device status. A platform without a feature answers `{ ok: false, error }` instead of failing.
- Width media queries: the runtimes report the window width so views compiled by `saola-compiler` 0.0.8 can choose a layout (`SaolaAdaptive` in SwiftUI, `Ctx::width()` on desktop). WinUI has no resize event yet and always uses the wide layout.
- Desktop: image element; a fixed width no longer centres a child of a row vertically; the GTK window opens at 1080×760.
- Android and SwiftUI apps that use camera, microphone, location, contacts or biometrics must declare the permission in `AndroidManifest.xml` / `Info.plist`.
- Windows is type-checked only.

## 0.3.0
- New feature `desktop`: the runtime of native desktop apps (GTK 4 + libadwaita on Linux, WinUI 3 on Windows), driven by the code `rust-saoc native-build --emit=rust` generates. It replaces the short-lived `saolakit` crate; an app shell depends on this crate renamed to `saolakit`, so generated code is unchanged. The refresh token is kept in the OS keychain, so the login survives a restart. Use `default-features = false` to leave Tauri out. Prototype: WinUI is type-checked only.
- The Tauri commands are unchanged and now sit behind the default feature `tauri`.

## 0.2.0
- SaolaKit, the runtime that `rust-saoc native-build` targets, ships in this repository for both platforms: `swift/` (Swift package, SwiftUI) and `kotlin/saolakit` (Android library, Jetpack Compose). Not part of the crate; the Rust Tauri commands are unchanged.
- Both sides carry the same pieces: `SaolaValue`, root view and router with the generated routes table, `SaolaHttpService` with Bearer auth (Keychain on Apple, Keystore on Android) and guard objects (`user`, `check`, `guest`, `id`), `SaolaLive` server-sent events that reconnect and follow the app lifecycle, `App` services (`Event`, `Store`, `Storage`, `I18n`) and the `Helper` functions translated scripts call (strings, arrays, math, dates, HTML, types).
- `spec/vectors` holds expected results generated from the real web client (`scripts/vectors.sh`); Swift and Kotlin tests run the same vectors so the three runtimes agree.

## 0.1.1
- The key rule (`saola.` prefix, at most 64 characters) is one function with its own test that runs on every platform, and a rejected key now says why.
- README: install with `cargo add saola-native` (it is on crates.io), the Rust 1.99 requirement and the `tauri init` `rust-version` pin, what was verified (macOS, iOS Simulator, Android emulator) and what was not (physical Android, token across an Android restart, Windows, Linux), how to run the tests.

## 0.1.0
- First release: `secure_get`, `secure_set`, `secure_delete` as Tauri commands over the OS keychain and the Android Keystore.
