//! The native side of Saola apps. Two features:
//!
//! - `tauri` (default): Tauri commands that keep login tokens in the OS keychain, described below.
//! - `desktop`: SaolaKit, the runtime of native desktop apps (GTK 4 on Linux, WinUI 3 on Windows, no WebView), called by the
//!   code `rust-saoc native-build --emit=rust` generates. The app shell renames this crate to `saolakit`.
//!
//! # Tauri
//!
//! The login tokens of a `@saolabs/client` bearer session live in the operating system's keychain
//! (Keychain on macOS and iOS, Credential Manager on Windows, Secret Service on Linux, Android Keystore), never in
//! script-readable storage. The page talks to three commands, `secure_get`, `secure_set` and `secure_delete`; the client's
//! `KeychainTokenStorage` calls them when it finds `__TAURI_INTERNALS__`.
//!
//! ```ignore
//! tauri::Builder::default()
//!     .invoke_handler(tauri::generate_handler![
//!         saola_native::secure_get,
//!         saola_native::secure_set,
//!         saola_native::secure_delete,
//!     ])
//! ```
//!
//! Entries are filed under the app's Tauri identifier, so two apps never see each other's tokens. Only keys that start with
//! `saola.` are accepted, so a call cannot reach any other entry. Where no keychain exists the commands return an error and
//! the client keeps the session in memory for that run.

/// The only keys the commands touch.
const PREFIX: &str = "saola.";
const MAX_KEY: usize = 64;

/// A key is accepted when it starts with `saola.` and is at most 64 bytes.
fn valid_key(key: &str) -> bool {
    key.starts_with(PREFIX) && key.len() <= MAX_KEY
}

/// Register the Android Keystore store. The commands do this by themselves on first use; call it at start-up only to learn
/// early that the store is unavailable. Does nothing on other platforms.
pub fn init() {
    #[cfg(target_os = "android")]
    store::android_ready();
}

#[cfg(feature = "tauri")]
pub mod commands {
    use super::store;
    use tauri::AppHandle;

    #[tauri::command]
    pub fn secure_get(app: AppHandle, key: String) -> Result<Option<String>, String> {
        store::get(&app.config().identifier, &key)
    }

    #[tauri::command]
    pub fn secure_set(app: AppHandle, key: String, value: String) -> Result<(), String> {
        store::set(&app.config().identifier, &key, &value)
    }

    #[tauri::command]
    pub fn secure_delete(app: AppHandle, key: String) -> Result<(), String> {
        store::delete(&app.config().identifier, &key)
    }

}
#[cfg(feature = "tauri")]
pub use commands::{secure_delete, secure_get, secure_set};

#[cfg(feature = "desktop")]
mod desktop;
#[cfg(feature = "desktop")]
pub use desktop::{App, Ctx, Handler, Node, Screen, Style, Value, app, js, json, node, report, run};

#[cfg(any(target_os = "macos", target_os = "ios", target_os = "windows", target_os = "linux", target_os = "android"))]
mod store {
    use super::{MAX_KEY, PREFIX, valid_key};

    #[cfg(target_os = "android")]
    pub fn android_ready() -> bool {
        use std::sync::OnceLock;
        static READY: OnceLock<bool> = OnceLock::new();
        *READY.get_or_init(|| match android_keyring::set_android_keyring_credential_builder() {
            Ok(()) => true,
            Err(error) => {
                eprintln!("android keystore unavailable: {error:?}");
                false
            }
        })
    }

    fn entry(service: &str, key: &str) -> Result<keyring::Entry, String> {
        if !valid_key(key) {
            return Err(format!("invalid key: it must start with `{PREFIX}` and be at most {MAX_KEY} characters"));
        }
        #[cfg(target_os = "android")]
        if !android_ready() {
            return Err("android keystore unavailable".into());
        }
        keyring::Entry::new(service, key).map_err(|e| e.to_string())
    }

    pub fn get(service: &str, key: &str) -> Result<Option<String>, String> {
        match entry(service, key)?.get_password() {
            Ok(value) => Ok(Some(value)),
            Err(keyring::Error::NoEntry) => Ok(None),
            Err(e) => Err(e.to_string()),
        }
    }

    pub fn set(service: &str, key: &str, value: &str) -> Result<(), String> {
        entry(service, key)?.set_password(value).map_err(|e| e.to_string())
    }

    pub fn delete(service: &str, key: &str) -> Result<(), String> {
        match entry(service, key)?.delete_credential() {
            Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
            Err(e) => Err(e.to_string()),
        }
    }
}

#[cfg(not(any(target_os = "macos", target_os = "ios", target_os = "windows", target_os = "linux", target_os = "android")))]
mod store {
    const NONE: &str = "keychain unavailable on this platform";
    pub fn get(_: &str, _: &str) -> Result<Option<String>, String> { Err(NONE.into()) }
    pub fn set(_: &str, _: &str, _: &str) -> Result<(), String> { Err(NONE.into()) }
    pub fn delete(_: &str, _: &str) -> Result<(), String> { Err(NONE.into()) }
}

#[cfg(test)]
mod key_tests {
    use super::{MAX_KEY, valid_key};

    /// Runs everywhere, including machines with no keychain (CI): the rule that keeps the commands away from foreign entries.
    #[test]
    fn only_saola_keys_up_to_the_limit_are_valid() {
        assert!(valid_key("saola.auth"));
        assert!(valid_key(&format!("saola.{}", "x".repeat(MAX_KEY - 6))));
        assert!(!valid_key(&format!("saola.{}", "x".repeat(MAX_KEY - 5))));
        assert!(!valid_key("auth"));
        assert!(!valid_key("Saola.auth"));
        assert!(!valid_key(" saola.auth"));
        assert!(!valid_key(""));
    }
}

#[cfg(all(test, any(target_os = "macos", target_os = "windows", target_os = "linux")))]
mod tests {
    use super::store;

    #[test]
    fn round_trips_through_the_os_keychain_and_rejects_foreign_keys() {
        let service = format!("org.saolabs.native-test.{}", std::process::id());
        let key = "saola.test";
        assert_eq!(store::get(&service, key).unwrap(), None);
        store::set(&service, key, r#"{"a":"1|abc","r":"2|def","e":1}"#).unwrap();
        assert_eq!(store::get(&service, key).unwrap().as_deref(), Some(r#"{"a":"1|abc","r":"2|def","e":1}"#));
        store::set(&service, key, "new").unwrap(); // overwrite
        assert_eq!(store::get(&service, key).unwrap().as_deref(), Some("new"));
        store::delete(&service, key).unwrap();
        store::delete(&service, key).unwrap(); // deleting twice is fine
        assert_eq!(store::get(&service, key).unwrap(), None);
        assert!(store::get(&service, "other.key").is_err());
        assert!(store::set(&service, &format!("saola.{}", "x".repeat(70)), "v").is_err());
    }

    #[test]
    fn two_apps_do_not_share_entries() {
        let (a, b) = (format!("org.saolabs.native-a.{}", std::process::id()), format!("org.saolabs.native-b.{}", std::process::id()));
        store::set(&a, "saola.auth", "A").unwrap();
        assert_eq!(store::get(&b, "saola.auth").unwrap(), None);
        store::delete(&a, "saola.auth").unwrap();
    }
}
