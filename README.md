# saola-native

Native-shell support for Saola apps built with Tauri: login tokens go to the operating system's secure store
(macOS/iOS Keychain, Windows Credential Manager, Linux Secret Service, **Android Keystore**).
Pure Rust — no Kotlin/Java sources and no Android SDK needed to depend on it.

```bash
cargo add saola-native --git https://github.com/saolabs/saola-native
```

```rust
// src/lib.rs of the Tauri app
tauri::Builder::default()
    .setup(|_| { saola_native::init(); Ok(()) })
    .invoke_handler(tauri::generate_handler![
        saola_native::secure_get,
        saola_native::secure_set,
        saola_native::secure_delete,
    ])
```

The client side is `KeychainTokenStorage` in `@saolabs/client` (it calls these three commands through `__TAURI_INTERNALS__`).

## Rules

- The keychain *service* is the Tauri app identifier, so two apps never share entries.
- Keys must start with `saola.` and be at most 64 characters; anything else is rejected.
- On a platform without a secure store the commands return an error — they never fall back to plain files.

## Android

The Keystore is reached over JNI by `android-keyring`; it is registered lazily by `init()`.
`cargo check --target aarch64-linux-android` is clean; running on a device has not been verified yet.

MIT
