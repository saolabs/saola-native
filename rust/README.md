# saolakit

Runtime for native Saola desktop apps, without a WebView: GTK 4 + libadwaita on Linux, WinUI 3 on Windows.
You do not write screens against this crate. `rust-saoc native-build --emit=rust` generates them from `.sao`
views and their CSS, and the generated code calls `saolakit`.

This is an early prototype. The API changes together with the compiler: use `saolakit` 0.1 with
`saola-compiler` 0.0.7.

## Use it

With [`saola-kit`](https://crates.io/crates/saola-kit), set `"engine": "native"` on a desktop target in
`sao.config.json` and run `cargo run -- saola:build linux` (or `windows`, `macos`). The shell it creates is:

```rust,ignore
#[path = "../generated/mod.rs"]
mod generated;

fn main() {
    saolakit::run(generated::APP);
}
```

`SAOLA_API_URL` overrides the server address at run time.

## Requirements

- Linux: GTK 4.12+, libadwaita 1.5+, OpenSSL and `pkg-config`
  (`libgtk-4-dev libadwaita-1-dev libssl-dev pkg-config`).
- macOS (to try the GTK build): `brew install gtk4 libadwaita pkgconf`.
- Windows: MSVC Rust and the Windows App Runtime.

## State

- The GTK renderer has been run on Linux. The WinUI renderer is type-checked only and has never run on Windows.
- The login token is kept in memory, so the app asks to sign in again after a restart.
- There is no back stack between screens and no installer packaging.
