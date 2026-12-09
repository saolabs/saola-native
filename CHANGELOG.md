# Changelog

## 0.1.1
- The key rule (`saola.` prefix, at most 64 characters) is one function with its own test that runs on every platform, and a rejected key now says why.
- README: install with `cargo add saola-native` (it is on crates.io), the Rust 1.99 requirement and the `tauri init` `rust-version` pin, what was verified (macOS, iOS Simulator, Android emulator) and what was not (physical Android, token across an Android restart, Windows, Linux), how to run the tests.

## 0.1.0
- First release: `secure_get`, `secure_set`, `secure_delete` as Tauri commands over the OS keychain and the Android Keystore.
