# saola-native

The native runtime of Saola apps:

- **iOS / Android**: the SwiftUI runtime (`swift/`, module `SaolaNative`) and the Compose runtime (`kotlin/saolanative`, package `dev.saola.saolanative`) that code from `rust-saoc native-build` runs on. `saola:build` compiles them into the app.
- **Desktop** (`desktop` feature): [native desktop apps](#native-desktop-apps) without a WebView (GTK 4 on Linux, WinUI 3 on Windows).
- **Keychain** (`saola_native::keychain`): login tokens in the OS secure store. Tauri apps use it through [`saola-tauri`](https://crates.io/crates/saola-tauri).

## Native desktop apps

You do not write screens against this crate. `rust-saoc native-build --emit=rust` (`saola-compiler` 0.0.7 or later)
generates them from `.sao` views and their CSS, and the generated code calls it under the name `saolanative`:

```toml
saola-native = { version = "0.3", default-features = false, features = ["desktop"] }
```

```rust,ignore
#[path = "../generated/mod.rs"]
mod generated;

fn main() {
    saola_native::run(generated::APP);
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
