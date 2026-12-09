# saola-native

Native-shell support for Saola apps built with Tauri: login tokens go to the operating system's secure store
(macOS/iOS Keychain, Windows Credential Manager, Linux Secret Service, **Android Keystore**).
Pure Rust — no Kotlin/Java sources and no Android SDK needed to depend on it.

```bash
cargo add saola-native
```

Needs Rust 1.99 or newer. `tauri init` pins `rust-version = "1.92"` in the app's `Cargo.toml`; raise it to `1.99` (or `cargo add saola-native --ignore-rust-version`). `cargo run -- saola:add native` (saola-kit) does the Tauri setup and this step for you.

```rust
// src/lib.rs of the Tauri app
tauri::Builder::default()
    .invoke_handler(tauri::generate_handler![
        saola_native::secure_get,
        saola_native::secure_set,
        saola_native::secure_delete,
    ])
```

The client side is `KeychainTokenStorage` in `@saolabs/client` (it calls these three commands through `__TAURI_INTERNALS__`).

## Verified

macOS (Tauri 2 `.app`), the iOS Simulator (iOS 27) and an Android emulator (API 35): the page, through `KeychainTokenStorage` from `@saolabs/client`, writes a token, reads it back through a second instance (so the in-memory copy cannot answer), is refused a key outside `saola.`, and clears it. Windows and Linux use the same crate (`keyring`) and have not been run here.

## Rules

- The keychain *service* is the Tauri app identifier, so two apps never share entries.
- Keys must start with `saola.` and be at most 64 characters; anything else is rejected.
- On a platform without a secure store the commands return an error — they never fall back to plain files.

## Android

The Keystore is reached over JNI by `android-keyring`, registered on first use (`saola_native::init()` does it early if you prefer; it is optional and does nothing elsewhere).
Verified on an Android 15 emulator (API 35, arm64, Google APIs): the same write / read-back / foreign-key / clear round trip passes through the Android Keystore. Not yet tried on a physical device, or whether a token survives an app restart on Android.

## Tests

`cargo test` runs the key rule everywhere and, on macOS, Windows and Linux, a round trip through the real OS keychain (it needs a desktop session; on a headless Linux box without a Secret Service the keychain tests fail, the key-rule test still passes).

MIT
