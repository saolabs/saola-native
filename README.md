# saola-native

The native side of Saola apps. Two features:

- `tauri` (default): login tokens for apps built with Tauri, described below.
- `desktop`: [native desktop apps](#native-desktop-apps) without a WebView (GTK 4 on Linux, WinUI 3 on Windows).

## Tauri

For apps built with Tauri, login tokens go to the operating system's secure store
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

### Verified

macOS (Tauri 2 `.app`), the iOS Simulator (iOS 27) and an Android emulator (API 35): the page, through `KeychainTokenStorage` from `@saolabs/client`, writes a token, reads it back through a second instance (so the in-memory copy cannot answer), is refused a key outside `saola.`, and clears it. Windows and Linux use the same crate (`keyring`) and have not been run here.

### Rules

- The keychain *service* is the Tauri app identifier, so two apps never share entries.
- Keys must start with `saola.` and be at most 64 characters; anything else is rejected.
- On a platform without a secure store the commands return an error — they never fall back to plain files.

### Android

The Keystore is reached over JNI by `android-keyring`, registered on first use (`saola_native::init()` does it early if you prefer; it is optional and does nothing elsewhere).
Verified on an Android 15 emulator (API 35, arm64, Google APIs): the same write / read-back / foreign-key / clear round trip passes through the Android Keystore. Not yet tried on a physical device, or whether a token survives an app restart on Android.

## Native desktop apps

You do not write screens against this crate. `rust-saoc native-build --emit=rust` (`saola-compiler` 0.0.7 or later)
generates them from `.sao` views and their CSS, and the generated code calls it under the name `saolakit`:

```toml
saolakit = { package = "saola-native", version = "0.3", default-features = false, features = ["desktop"] }
```

```rust,ignore
#[path = "../generated/mod.rs"]
mod generated;

fn main() {
    saolakit::run(generated::APP);
}
```

With [`saola-kit`](https://crates.io/crates/saola-kit), set `"engine": "native"` on a desktop target in `sao.config.json`
and run `cargo run -- saola:build linux` (or `windows`, `macos`): it writes that shell for you.
`SAOLA_API_URL` overrides the server address at run time.

Requirements:

- Linux: GTK 4.12+ and libadwaita 1.5+ (`libgtk-4-dev libadwaita-1-dev libssl-dev libdbus-1-dev pkg-config`).
- macOS (to try the GTK build): `brew install gtk4 libadwaita pkgconf`.
- Windows: MSVC Rust and the Windows App Runtime.

This is an early prototype:

- The GTK renderer has been run on Linux, including a login that survives a restart. The WinUI renderer is type-checked only and has never run on Windows.
- The refresh token is kept in the OS keychain. Without one the login lasts until the app closes.
- There is no back stack between screens and no installer packaging.

## Tests

`cargo test` runs the key rule everywhere and, on macOS, Windows and Linux, a round trip through the real OS keychain (it needs a desktop session; on a headless Linux box without a Secret Service the keychain tests fail, the key-rule test still passes).

MIT
