# Changelog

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
