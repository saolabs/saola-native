//! Runtime desktop native (feature `desktop`), được xuất ở gốc crate; vỏ app đổi tên crate thành `saolanative`.
//! SaolaNative desktop: giá trị kiểu JS (`js`), dịch vụ `App.*` (`app`), cây giao diện (`node`) và bộ dựng widget của từng hệ.

pub mod app;
pub mod js;
mod native;
mod powershell;
pub mod node;

#[cfg_attr(windows, path = "winui.rs")]
#[cfg_attr(not(windows), path = "gtk_ui.rs")]
mod ui;

pub use app::{App, Ctx, Screen};
pub use node::{Handler, Node, Style};
pub use serde_json::{Value, json};
pub use ui::run;

/// Lỗi không được script bắt: in ra như console của web.
pub fn report(result: Result<Value, Value>) {
    if let Err(error) = result {
        eprintln!("saola: lỗi không bắt: {error}");
    }
}
