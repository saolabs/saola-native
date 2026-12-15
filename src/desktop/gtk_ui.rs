//! Dựng cây `Node` bằng GTK4/libadwaita: giữ widget cũ theo (key, loại), chỉ sửa chỗ khác.
//! Bố cục (flex, gap, căn, max-width) thành thuộc tính widget; phần nhìn (màu, viền, padding…) đi thẳng vào CSS của GTK.

use std::cell::{Cell, RefCell};
use std::collections::HashSet;
use std::rc::Rc;
use std::sync::{Arc, Mutex};

use adw::prelude::*;
use gtk::{Align, Orientation, glib};

use crate::app::{self, App, Ctx};
use crate::node::{Handler, Look, Node, color};

static LOADED_FONT_DIRS: Mutex<Option<HashSet<String>>> = Mutex::new(None);

fn register_font_dir(dir: &str) {
    if dir.is_empty() {
        return;
    }
    let mut guard = LOADED_FONT_DIRS.lock().unwrap();
    let set = guard.get_or_insert_with(HashSet::new);
    if !set.insert(dir.to_string()) {
        return;
    }
    let Ok(entries) = std::fs::read_dir(dir) else { return };
    for entry in entries.flatten() {
        let p = entry.path();
        if p.extension().and_then(|e| e.to_str()).is_some_and(|e| e.eq_ignore_ascii_case("ttf") || e.eq_ignore_ascii_case("otf")) {
            register_font_file(&p);
        }
    }
}

#[cfg(target_os = "macos")]
fn register_font_file(path: &std::path::Path) {
    use std::ffi::c_void;
    #[link(name = "CoreFoundation", kind = "framework")]
    unsafe extern "C" {
        fn CFURLCreateFromFileSystemRepresentation(alloc: *const c_void, buffer: *const u8, buf_len: isize, is_dir: u8) -> *const c_void;
        fn CFRelease(cf: *const c_void);
    }
    #[link(name = "CoreText", kind = "framework")]
    unsafe extern "C" {
        fn CTFontManagerRegisterFontsForURL(font_url: *const c_void, scope: u32, error: *mut *const c_void) -> bool;
    }
    let bytes = path.as_os_str().as_encoded_bytes();
    unsafe {
        let url = CFURLCreateFromFileSystemRepresentation(std::ptr::null(), bytes.as_ptr(), bytes.len() as isize, 0);
        if !url.is_null() {
            let _ = CTFontManagerRegisterFontsForURL(url, 1, std::ptr::null_mut());
            CFRelease(url);
        }
    }
}

#[cfg(all(unix, not(target_os = "macos")))]
fn register_font_file(path: &std::path::Path) {
    use std::ffi::CString;
    unsafe extern "C" {
        fn FcConfigAppFontAddFile(config: *mut std::ffi::c_void, file: *const std::ffi::c_char) -> i32;
    }
    if let Some(s) = path.to_str()
        && let Ok(cs) = CString::new(s)
    {
        unsafe {
            let _ = FcConfigAppFontAddFile(std::ptr::null_mut(), cs.as_ptr());
        }
    }
}

#[cfg(not(unix))]
fn register_font_file(_path: &std::path::Path) {}

/// Reset kiểu mặc định của theme: mọi thứ nhìn thấy đến từ CSS của app.
const BASE: &str = "
headerbar { background: transparent; box-shadow: none; }
button { background: none; border: none; box-shadow: none; padding: 0; min-height: 0; min-width: 0; font-weight: normal; }
entry { background: none; border: none; box-shadow: none; min-height: 0; padding: 0; }
";

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Column,
    Row,
    Button,
    Label,
    Entry,
    Password,
    Image,
    Svg,
}

#[derive(Default)]
struct Slot {
    ctx: Option<Ctx>,
    click: Option<Handler>,
    bind: Option<&'static str>,
    svg_paths: String,
    svg_color: (u8, u8, u8, u8),
    svg_stroke: f64,
    svg_filled: bool,
}

struct Live {
    key: String,
    kind: Kind,
    /// Widget gắn vào cha (là `Clamp` khi có `max-width`).
    widget: gtk::Widget,
    /// Nơi chứa con.
    inner: Option<gtk::Box>,
    class: Option<String>,
    slot: Rc<RefCell<Slot>>,
    /// Đang ghi giá trị vào ô nhập: bỏ qua sự kiện `changed` do chính mình gây ra.
    writing: Rc<Cell<bool>>,
    children: Vec<Live>,
}

/// Điều cha quyết định cho con.
#[derive(Clone, Copy)]
struct Parent {
    row: bool,
    flex: bool,
    align: &'static str,
    text_align: &'static str,
}

struct Sheet {
    dark: bool,
    rules: Vec<(String, String)>,
    dirty: bool,
}

impl Sheet {
    /// `decoration` (gạch ngang…) không tự kế thừa trong CSS nên áp thêm, riêng nó, cho nhãn bên trong.
    fn class(&mut self, body: String, decoration: &str) -> String {
        let key = (body, decoration.to_owned());
        let index = match self.rules.iter().position(|k| *k == key) {
            Some(i) => i,
            None => {
                self.rules.push(key);
                self.dirty = true;
                self.rules.len() - 1
            }
        };
        format!("s{index}")
    }

    fn css(&self) -> String {
        let mut out = String::from(BASE);
        for (i, (body, decoration)) in self.rules.iter().enumerate() {
            out.push_str(&format!(".s{i} {{ {body} }}\n"));
            if !decoration.is_empty() {
                out.push_str(&format!(".s{i} label {{ text-decoration-line: {decoration}; }}\n"));
            }
        }
        out
    }
}

/// Khai báo CSS mà GTK hiểu. `min-width/height`, `width/height` của web tính cả padding + viền; GTK thì không.
fn gtk_css(look: &Look) -> String {
    const PASS: &[&str] = &[
        "color", "background-color", "opacity", "font-size", "font-weight", "font-style",
        "font-family", "font-variant-numeric", "line-height", "letter-spacing",
        "text-decoration-line", "text-transform", "box-shadow",
    ];
    let mut out = String::new();
    for (prop, value) in &look.0 {
        let pass = PASS.contains(prop)
            || (prop.starts_with("padding-") && !value.contains('%'))
            || (prop.starts_with("margin-") && *value != "auto" && !value.contains('%'))
            || (prop.starts_with("border-") && !matches!(*prop, "border-collapse" | "border-spacing"));
        if pass {
            out.push_str(&format!("{prop}: {value}; "));
        }
    }
    for (side, a, b) in [("height", "top", "bottom"), ("width", "left", "right")] {
        let Some(size) = look.px(&format!("min-{side}")).or_else(|| look.px(side)) else { continue };
        let extra: f64 = [a, b]
            .iter()
            .map(|s| look.px(&format!("padding-{s}")).unwrap_or(0.0) + look.px(&format!("border-{s}-width")).unwrap_or(0.0))
            .sum();
        out.push_str(&format!("min-{side}: {}px; ", (size - extra).max(0.0)));
    }
    out
}

fn kind_of(node: &Node, look: &Look) -> Kind {
    match node.tag {
        _ if !look.get("-sui-svg").is_empty() => Kind::Svg,
        "input" | "textarea" if node.password => Kind::Password,
        "input" | "textarea" => Kind::Entry,
        "button" => Kind::Button,
        "a" if node.on_click.is_some() => Kind::Button,
        "img" => Kind::Image,
        _ if node.text.is_some() && node.children.is_empty() => Kind::Label,
        _ if matches!(look.get("display"), "flex" | "inline-flex") && !look.get("flex-direction").starts_with("column") => Kind::Row,
        _ => Kind::Column,
    }
}

fn run_slot(slot: &Rc<RefCell<Slot>>, pick: fn(&Slot) -> Option<Handler>) {
    let slot = slot.borrow();
    if let (Some(ctx), Some(handler)) = (&slot.ctx, pick(&slot)) {
        ctx.spawn(handler);
    }
}

fn create(key: String, kind: Kind) -> Live {
    let slot: Rc<RefCell<Slot>> = Rc::default();
    let writing = Rc::new(Cell::new(false));
    let mut inner = None;
    let widget: gtk::Widget = match kind {
        Kind::Column | Kind::Row => {
            let orientation = if kind == Kind::Row { Orientation::Horizontal } else { Orientation::Vertical };
            let widget = gtk::Box::new(orientation, 0);
            inner = Some(widget.clone());
            widget.upcast()
        }
        Kind::Button => {
            let button = gtk::Button::new();
            let content = gtk::Box::new(Orientation::Horizontal, 0);
            button.set_child(Some(&content));
            inner = Some(content);
            let s = slot.clone();
            button.connect_clicked(move |_| run_slot(&s, |s| s.click.clone()));
            button.upcast()
        }
        Kind::Label => {
            let label = gtk::Label::builder().wrap(true).build();
            let s = slot.clone();
            label.connect_activate_link(move |_, uri| {
                let slot = s.borrow();
                if let Some(ctx) = &slot.ctx
                    && let Some(route) = uri.strip_prefix("saola://")
                {
                    let c = ctx.clone();
                    let r = route.to_string();
                    c.spawn(Arc::new(move |ctx| ctx.navigate(&serde_json::Value::String(r.clone()))));
                    return glib::Propagation::Stop;
                }
                glib::Propagation::Proceed
            });
            label.upcast()
        }
        Kind::Image => gtk::Picture::new().upcast(),
        Kind::Svg => {
            let area = gtk::DrawingArea::new();
            let s = slot.clone();
            area.set_draw_func(move |_, cr, w, h| {
                let slot = s.borrow();
                let (a, r, g, b) = slot.svg_color;
                cr.set_source_rgba(r as f64 / 255.0, g as f64 / 255.0, b as f64 / 255.0, a as f64 / 255.0);
                let size = (w.min(h) as f64).max(1.0);
                let scale = size / 24.0;
                cr.save().ok();
                cr.translate((w as f64 - 24.0 * scale) * 0.5, (h as f64 - 24.0 * scale) * 0.5);
                cr.scale(scale, scale);
                cr.set_line_width(slot.svg_stroke);
                cr.set_line_cap(gtk::cairo::LineCap::Round);
                cr.set_line_join(gtk::cairo::LineJoin::Round);
                for path_d in slot.svg_paths.split('|').filter(|p| !p.is_empty()) {
                    draw_svg_path(cr, path_d);
                    if slot.svg_filled {
                        let _ = cr.fill_preserve();
                    }
                    let _ = cr.stroke();
                }
                cr.restore().ok();
            });
            area.upcast()
        }
        Kind::Entry | Kind::Password => {
            let widget: gtk::Widget = if kind == Kind::Password { gtk::PasswordEntry::new().upcast() } else { gtk::Entry::new().upcast() };
            let editable = widget.clone().dynamic_cast::<gtk::Editable>().expect("ô nhập");
            let (s, w) = (slot.clone(), writing.clone());
            editable.connect_changed(move |e| {
                let slot = s.borrow();
                if let (false, Some(ctx), Some(name)) = (w.get(), &slot.ctx, slot.bind) {
                    ctx.input(name, &e.text());
                }
            });
            widget
        }
    };
    Live { key, kind, widget, inner, class: None, slot, writing, children: Vec::new() }
}

fn set_class(widget: &gtk::Widget, old: &mut Option<String>, new: Option<String>) {
    if *old != new {
        if let Some(old) = old {
            widget.remove_css_class(old);
        }
        if let Some(new) = &new {
            widget.add_css_class(new);
        }
        *old = new;
    }
}

fn update(live: &mut Live, node: &Node, parent: Parent, ctx: &Ctx, sheet: &mut Sheet) {
    let look = Look(node.style.resolve(sheet.dark));
    register_font_dir(look.get("-sui-font-dir"));
    let svg_color = color(look.get("color")).unwrap_or((255, 26, 27, 31));
    let svg_stroke = look.px("-sui-stroke-width").unwrap_or(2.0);
    let svg_filled = look.get("-sui-filled") == "true";
    {
        let mut slot = live.slot.borrow_mut();
        *slot = Slot {
            ctx: Some(ctx.clone()),
            click: node.on_click.clone(),
            bind: node.bind,
            svg_paths: look.get("-sui-svg").to_string(),
            svg_color,
            svg_stroke,
            svg_filled,
        };
    }
    // phần nhìn. `Clamp` chỉ canh bề rộng: kiểu đặt lên widget bên trong.
    let styled: gtk::Widget = match (live.widget.is::<adw::Clamp>(), &live.inner) {
        (true, Some(inner)) => inner.clone().upcast(),
        _ => live.widget.clone(),
    };
    let css = gtk_css(&look);
    let class = (!css.is_empty()).then(|| sheet.class(css, look.get("text-decoration-line")));
    set_class(&styled, &mut live.class, class);

    // bố cục trong cha
    let w = &live.widget;
    let grows = look.grows();
    let full = look.get("width") == "100%";
    let auto = look.get("margin-left") == "auto" && look.get("margin-right") == "auto";
    let cross = |stretch: Align| match parent.align {
        "center" => Align::Center,
        "flex-start" | "start" => Align::Start,
        "flex-end" | "end" => Align::End,
        _ => stretch,
    };
    w.set_hexpand(if parent.row { grows || full } else { full });
    let (halign, valign) = if parent.row {
        // chỉ chiều cao cố định mới canh giữa theo mặc định; chiều rộng không đụng tới trục dọc
        (Align::Fill, cross(if look.px("height").is_some() { Align::Center } else { Align::Fill }))
    } else {
        let shrink = !parent.flex && live.kind == Kind::Button;
        (cross(if shrink { Align::Start } else { Align::Fill }), Align::Fill)
    };
    w.set_halign(if auto || full { Align::Fill } else { halign });
    w.set_valign(valign);
    w.set_visible(look.get("display") != "none");
    w.set_sensitive(!node.disabled);
    if look.get("overflow") == "hidden" {
        w.set_overflow(gtk::Overflow::Hidden);
    }

    let text_align = match look.get("text-align") {
        "" => parent.text_align,
        v => v,
    };
    let text_align = if live.kind == Kind::Button && text_align.is_empty() && !matches!(look.get("display"), "flex" | "inline-flex") {
        "center"
    } else {
        text_align
    };

    match live.kind {
        Kind::Label => {
            let label = live.widget.downcast_ref::<gtk::Label>().expect("nhãn");
            let text = node.text.as_deref().unwrap_or_default();
            if look.get("-sui-markup") == "true" {
                label.set_markup(text);
            } else if label.text() != text {
                label.set_text(text);
            }
            if let Some(max_lines) = look.px("-sui-max-lines") {
                let n = max_lines as i32;
                label.set_lines(n);
                label.set_single_line_mode(n == 1);
            } else {
                label.set_lines(-1);
                label.set_single_line_mode(false);
            }
            label.set_ellipsize(if look.get("-sui-ellipsis") == "true" {
                gtk::pango::EllipsizeMode::End
            } else {
                gtk::pango::EllipsizeMode::None
            });
            label.set_selectable(look.get("-sui-selectable") == "true");
            let x = match text_align {
                "center" => 0.5,
                "right" | "end" => 1.0,
                _ => 0.0,
            };
            label.set_xalign(x);
            label.set_justify(if x == 0.5 { gtk::Justification::Center } else { gtk::Justification::Left });
        }
        Kind::Image => {
            let picture = live.widget.downcast_ref::<gtk::Picture>().expect("ảnh");
            let fit = match look.get("-sui-fit") {
                "contain" => gtk::ContentFit::Contain,
                "fill" => gtk::ContentFit::Fill,
                "none" => gtk::ContentFit::ScaleDown,
                _ => gtk::ContentFit::Cover,
            };
            picture.set_content_fit(fit);
            let path = std::path::PathBuf::from(&node.value);
            if picture.file().and_then(|f| f.path()).as_ref() != Some(&path) {
                picture.set_filename(Some(path));
            }
        }
        Kind::Svg => {
            let area = live.widget.downcast_ref::<gtk::DrawingArea>().expect("svg");
            let w = look.px("width").unwrap_or(24.0) as i32;
            let h = look.px("height").unwrap_or(24.0) as i32;
            area.set_content_width(w.max(1));
            area.set_content_height(h.max(1));
            area.queue_draw();
        }
        Kind::Entry | Kind::Password => {
            live.widget.set_property("placeholder-text", &node.placeholder);
            let editable = live.widget.clone().dynamic_cast::<gtk::Editable>().expect("ô nhập");
            if editable.text() != node.value {
                live.writing.set(true);
                editable.set_text(&node.value);
                live.writing.set(false);
            }
        }
        _ => {}
    }

    let Some(inner) = live.inner.clone() else { return };
    let flex = matches!(look.get("display"), "flex" | "inline-flex");
    let row = match live.kind {
        Kind::Row => true,
        Kind::Button => !(flex && look.get("flex-direction").starts_with("column")),
        _ => false,
    };
    inner.set_spacing(look.px("column-gap").or_else(|| look.px("row-gap")).or_else(|| look.px("gap")).unwrap_or(0.0) as i32);
    if live.kind == Kind::Button {
        // nút thường canh nội dung vào giữa; nút `display: flex` theo trái
        inner.set_halign(if flex || matches!(text_align, "left" | "start") { Align::Fill } else { Align::Center });
        inner.set_valign(Align::Center);
    }
    let under = Parent {
        row,
        flex: flex || live.kind == Kind::Button,
        align: look.get("align-items"),
        text_align,
    };
    // nút/thẻ chỉ có chữ kèm `::before`: chữ là một nhãn đứng sau
    let mut wanted: Vec<Node> = node.children.clone();
    if let Some(text) = node.text.as_ref().filter(|_| live.kind != Kind::Label) {
        let mut label = Node::new("#text", "#text");
        label.text = Some(text.clone());
        wanted.push(label);
    }
    patch(&mut live.children, &inner, &wanted, under, ctx, sheet);
}

fn patch(live: &mut Vec<Live>, container: &gtk::Box, nodes: &[Node], parent: Parent, ctx: &Ctx, sheet: &mut Sheet) {
    let mut old = std::mem::take(live);
    let mut previous: Option<gtk::Widget> = None;
    for node in nodes {
        let look = Look(node.style.resolve(sheet.dark));
        let kind = kind_of(node, &look);
        let max_width = look.px("max-width");
        let found = old.iter().position(|l| l.key == node.key && l.kind == kind && l.widget.is::<adw::Clamp>() == max_width.is_some());
        let mut item = match found {
            Some(i) => old.remove(i),
            None => {
                let mut item = create(node.key.clone(), kind);
                if max_width.is_some() {
                    item.widget = adw::Clamp::builder().child(&item.widget).build().upcast();
                }
                container.append(&item.widget);
                item
            }
        };
        if let (Some(max), Some(clamp)) = (max_width, item.widget.downcast_ref::<adw::Clamp>()) {
            clamp.set_maximum_size(max as i32);
            clamp.set_tightening_threshold(max as i32);
        }
        update(&mut item, node, parent, ctx, sheet);
        container.reorder_child_after(&item.widget, previous.as_ref());
        previous = Some(item.widget.clone());
        live.push(item);
    }
    for gone in old {
        container.remove(&gone.widget);
    }
}

/// Bộ nhớ tạm chỉ đụng được từ luồng giao diện; script chạy ở luồng khác.
pub(super) fn set_clipboard(text: &str) -> Result<(), String> {
    let text = text.to_string();
    glib::MainContext::default().invoke(move || {
        if let Some(display) = gtk::gdk::Display::default() {
            display.clipboard().set_text(&text);
        }
    });
    Ok(())
}

/// Hộp chọn tệp của hệ; chặn luồng script (không phải luồng giao diện) tới khi người dùng chọn xong.
pub(super) fn pick_file(images: bool) -> Result<std::path::PathBuf, String> {
    let (send, receive) = std::sync::mpsc::channel();
    glib::MainContext::default().invoke(move || {
        let dialog = gtk::FileDialog::new();
        if images {
            let filter = gtk::FileFilter::new();
            filter.set_name(Some("Ảnh"));
            filter.add_mime_type("image/*");
            dialog.set_default_filter(Some(&filter));
        }
        let parent = gtk::gio::Application::default().and_downcast::<gtk::Application>().and_then(|app| app.active_window());
        dialog.open(parent.as_ref(), None::<&gtk::gio::Cancellable>, move |chosen| {
            let _ = send.send(chosen.ok().and_then(|file| file.path()));
        });
    });
    receive.recv().ok().flatten().ok_or_else(|| "Đã hủy.".into())
}

pub(super) fn clipboard() -> Result<String, String> {
    let (send, receive) = std::sync::mpsc::channel();
    glib::MainContext::default().invoke(move || {
        let Some(display) = gtk::gdk::Display::default() else { return };
        display.clipboard().read_text_async(None::<&gtk::gio::Cancellable>, move |read| {
            let _ = send.send(read.ok().flatten().map(|s| s.to_string()).unwrap_or_default());
        });
    });
    receive.recv_timeout(std::time::Duration::from_secs(5)).map_err(|_| "Không đọc được bộ nhớ tạm.".into())
}

pub fn run(app: App) {
    let application = adw::Application::builder().application_id(app.id).build();
    application.connect_activate(move |application| build(application, app));
    application.run();
}

fn build(application: &adw::Application, app: App) {
    // một kênh cho mọi lý do vẽ lại: state đổi (từ luồng script) hoặc đổi sáng/tối
    let (sender, receiver) = async_channel::unbounded::<()>();
    let changed = sender.clone();
    let ctx = app::start(app, move || {
        let _ = changed.send_blocking(());
    });
    let provider = gtk::CssProvider::new();
    gtk::style_context_add_provider_for_display(
        &gtk::gdk::Display::default().expect("không có màn hình"),
        &provider,
        gtk::STYLE_PROVIDER_PRIORITY_APPLICATION,
    );
    let host = gtk::Box::new(Orientation::Vertical, 0);
    let scroll = gtk::ScrolledWindow::builder().child(&host).vexpand(true).hscrollbar_policy(gtk::PolicyType::Never).build();
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(&adw::HeaderBar::new());
    toolbar.set_content(Some(&scroll));
    let window = adw::ApplicationWindow::builder()
        .application(application)
        .title(app.title)
        .default_width(1080)
        .default_height(760)
        .content(&toolbar)
        .build();

    let style = adw::StyleManager::default();
    let mut live: Vec<Live> = Vec::new();
    let mut sheet = Sheet { dark: false, rules: Vec::new(), dirty: true };
    let mut window_class = None;
    let frame = window.clone();
    let mut draw = move |ctx: &Ctx| {
        sheet.dark = adw::StyleManager::default().is_dark();
        let page = ctx.current();
        let root = page.render();
        // nền và màu chữ của `html/body` áp cho cả cửa sổ; bố cục của `body` nằm ở chính nút gốc
        let css = gtk_css(&Look(root.style.resolve(sheet.dark).into_iter().filter(|(p, _)| matches!(*p, "color" | "background-color")).collect()));
        let class = (!css.is_empty()).then(|| sheet.class(css, ""));
        set_class(frame.upcast_ref(), &mut window_class, class);
        let top = Parent { row: false, flex: false, align: "", text_align: "" };
        patch(&mut live, &host, std::slice::from_ref(&root), top, &page, &mut sheet);
        if std::mem::take(&mut sheet.dirty) {
            provider.load_from_string(&sheet.css());
        }
    };
    // bề ngang cho bố cục theo `@media`; `layout` của surface bắn cả khi phóng to hết màn hình
    let sizing = ctx.clone();
    window.connect_realize(move |window| {
        let ctx = sizing.clone();
        if let Some(surface) = window.surface() {
            surface.connect_layout(move |_, width, _| ctx.resize(width));
        }
    });
    draw(&ctx);
    style.connect_dark_notify(move |_| {
        let _ = sender.send_blocking(());
    });
    glib::spawn_future_local(async move {
        while receiver.recv().await.is_ok() {
            while receiver.try_recv().is_ok() {} // gộp các yêu cầu dồn lại
            draw(&ctx);
        }
    });
    window.present();
}

fn draw_svg_path(cr: &gtk::cairo::Context, d: &str) {
    let chars: Vec<char> = d.chars().collect();
    let mut i = 0usize;
    let skip_sep = |i: &mut usize| {
        while *i < chars.len() && (chars[*i].is_ascii_whitespace() || chars[*i] == ',') {
            *i += 1;
        }
    };
    let next_num = |i: &mut usize| -> Option<f64> {
        skip_sep(i);
        let s = *i;
        if *i < chars.len() && matches!(chars[*i], '+' | '-') {
            *i += 1;
        }
        let mut dot = false;
        while *i < chars.len() {
            let c = chars[*i];
            if c.is_ascii_digit() {
                *i += 1;
            } else if c == '.' && !dot {
                dot = true;
                *i += 1;
            } else {
                break;
            }
        }
        if *i > s {
            chars[s..*i].iter().collect::<String>().parse().ok()
        } else {
            *i = s;
            None
        }
    };
    let next_flag = |i: &mut usize| -> Option<bool> {
        skip_sep(i);
        if *i < chars.len() && matches!(chars[*i], '0' | '1') {
            let v = chars[*i] == '1';
            *i += 1;
            Some(v)
        } else {
            None
        }
    };
    let mut cmd = 'M';
    let (mut cx, mut cy) = (0.0f64, 0.0f64);
    let (mut sx, mut sy) = (0.0f64, 0.0f64);
    let (mut lc, mut lq): (Option<(f64, f64)>, Option<(f64, f64)>) = (None, None);
    cr.new_path();
    while i < chars.len() {
        skip_sep(&mut i);
        if i >= chars.len() {
            break;
        }
        if "MmLlHhVvCcSsQqTtAaZz".contains(chars[i]) {
            cmd = chars[i];
            i += 1;
            if matches!(cmd, 'Z' | 'z') {
                cr.close_path();
                cx = sx;
                cy = sy;
                lc = None;
                lq = None;
                continue;
            }
        } else if cmd == 'M' {
            cmd = 'L';
        } else if cmd == 'm' {
            cmd = 'l';
        }
        let rel = cmd.is_ascii_lowercase();
        let (ox, oy) = if rel { (cx, cy) } else { (0.0, 0.0) };
        match cmd.to_ascii_uppercase() {
            'M' => {
                let (Some(x), Some(y)) = (next_num(&mut i), next_num(&mut i)) else { break };
                cx = x + ox;
                cy = y + oy;
                sx = cx;
                sy = cy;
                cr.move_to(cx, cy);
                lc = None;
                lq = None;
            }
            'L' => {
                let (Some(x), Some(y)) = (next_num(&mut i), next_num(&mut i)) else { break };
                cx = x + ox;
                cy = y + oy;
                cr.line_to(cx, cy);
                lc = None;
                lq = None;
            }
            'H' => {
                let Some(x) = next_num(&mut i) else { break };
                cx = x + ox;
                cr.line_to(cx, cy);
                lc = None;
                lq = None;
            }
            'V' => {
                let Some(y) = next_num(&mut i) else { break };
                cy = y + oy;
                cr.line_to(cx, cy);
                lc = None;
                lq = None;
            }
            'C' => {
                let (Some(x1), Some(y1), Some(x2), Some(y2), Some(x), Some(y)) = (
                    next_num(&mut i), next_num(&mut i), next_num(&mut i), next_num(&mut i), next_num(&mut i), next_num(&mut i),
                ) else { break };
                let (c2x, c2y) = (x2 + ox, y2 + oy);
                cx = x + ox;
                cy = y + oy;
                cr.curve_to(x1 + ox, y1 + oy, c2x, c2y, cx, cy);
                lc = Some((c2x, c2y));
                lq = None;
            }
            'S' => {
                let (Some(x2), Some(y2), Some(x), Some(y)) = (next_num(&mut i), next_num(&mut i), next_num(&mut i), next_num(&mut i)) else { break };
                let (c1x, c1y) = lc.map_or((cx, cy), |(px, py)| (2.0 * cx - px, 2.0 * cy - py));
                let (c2x, c2y) = (x2 + ox, y2 + oy);
                cx = x + ox;
                cy = y + oy;
                cr.curve_to(c1x, c1y, c2x, c2y, cx, cy);
                lc = Some((c2x, c2y));
                lq = None;
            }
            'Q' => {
                let (Some(x1), Some(y1), Some(x), Some(y)) = (next_num(&mut i), next_num(&mut i), next_num(&mut i), next_num(&mut i)) else { break };
                let (qx, qy) = (x1 + ox, y1 + oy);
                let (nx, ny) = (x + ox, y + oy);
                cr.curve_to(cx + 2.0 / 3.0 * (qx - cx), cy + 2.0 / 3.0 * (qy - cy), nx + 2.0 / 3.0 * (qx - nx), ny + 2.0 / 3.0 * (qy - ny), nx, ny);
                cx = nx;
                cy = ny;
                lq = Some((qx, qy));
                lc = None;
            }
            'T' => {
                let (Some(x), Some(y)) = (next_num(&mut i), next_num(&mut i)) else { break };
                let (qx, qy) = lq.map_or((cx, cy), |(px, py)| (2.0 * cx - px, 2.0 * cy - py));
                let (nx, ny) = (x + ox, y + oy);
                cr.curve_to(cx + 2.0 / 3.0 * (qx - cx), cy + 2.0 / 3.0 * (qy - cy), nx + 2.0 / 3.0 * (qx - nx), ny + 2.0 / 3.0 * (qy - ny), nx, ny);
                cx = nx;
                cy = ny;
                lq = Some((qx, qy));
                lc = None;
            }
            'A' => {
                let (Some(rx0), Some(ry0), Some(rot), Some(large), Some(sweep), Some(x), Some(y)) = (
                    next_num(&mut i), next_num(&mut i), next_num(&mut i), next_flag(&mut i), next_flag(&mut i), next_num(&mut i), next_num(&mut i),
                ) else { break };
                let (nx, ny) = (x + ox, y + oy);
                svg_arc(cr, cx, cy, nx, ny, rx0, ry0, rot, large, sweep);
                cx = nx;
                cy = ny;
                lc = None;
                lq = None;
            }
            _ => break,
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn svg_arc(cr: &gtk::cairo::Context, ax: f64, ay: f64, bx: f64, by: f64, rx0: f64, ry0: f64, rot: f64, large: bool, sweep: bool) {
    let (mut rx, mut ry) = (rx0.abs(), ry0.abs());
    if (ax - bx).abs() < 1e-9 && (ay - by).abs() < 1e-9 {
        return;
    }
    if rx == 0.0 || ry == 0.0 {
        cr.line_to(bx, by);
        return;
    }
    let phi = rot.to_radians();
    let (cos_p, sin_p) = (phi.cos(), phi.sin());
    let (dx, dy) = ((ax - bx) * 0.5, (ay - by) * 0.5);
    let x1 = cos_p * dx + sin_p * dy;
    let y1 = -sin_p * dx + cos_p * dy;
    let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry);
    if lambda > 1.0 {
        let s = lambda.sqrt();
        rx *= s;
        ry *= s;
    }
    let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1;
    let den = rx * rx * y1 * y1 + ry * ry * x1 * x1;
    let mut coef = if den == 0.0 { 0.0 } else { (num / den).max(0.0).sqrt() };
    if large == sweep {
        coef = -coef;
    }
    let cxp = coef * rx * y1 / ry;
    let cyp = -coef * ry * x1 / rx;
    let cx = cos_p * cxp - sin_p * cyp + (ax + bx) * 0.5;
    let cy = sin_p * cxp + cos_p * cyp + (ay + by) * 0.5;
    let angle = |ux: f64, uy: f64, vx: f64, vy: f64| -> f64 {
        let dot = ux * vx + uy * vy;
        let len = (ux * ux + uy * uy).sqrt() * (vx * vx + vy * vy).sqrt();
        let mut ang = if len == 0.0 { 0.0 } else { (dot / len).clamp(-1.0, 1.0).acos() };
        if ux * vy - uy * vx < 0.0 {
            ang = -ang;
        }
        ang
    };
    let theta1 = angle(1.0, 0.0, (x1 - cxp) / rx, (y1 - cyp) / ry);
    let mut delta = angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry);
    if !sweep && delta > 0.0 {
        delta -= 2.0 * std::f64::consts::PI;
    }
    if sweep && delta < 0.0 {
        delta += 2.0 * std::f64::consts::PI;
    }
    let segs = (delta.abs() / (std::f64::consts::FRAC_PI_2)).ceil().max(1.0) as usize;
    let step = delta / segs as f64;
    let t = (4.0 / 3.0) * (step * 0.25).tan();
    let mut th = theta1;
    let map = |ex: f64, ey: f64| -> (f64, f64) {
        (cos_p * rx * ex - sin_p * ry * ey + cx, sin_p * rx * ex + cos_p * ry * ey + cy)
    };
    for _ in 0..segs {
        let (c1, s1) = (th.cos(), th.sin());
        let (c2, s2) = ((th + step).cos(), (th + step).sin());
        let p1 = map(c1 - t * s1, s1 + t * c1);
        let p2 = map(c2 + t * s2, s2 - t * c2);
        let pe = map(c2, s2);
        cr.curve_to(p1.0, p1.1, p2.0, p2.1, pe.0, pe.1);
        th += step;
    }
}
