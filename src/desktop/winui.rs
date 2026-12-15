//! Dựng cây `Node` bằng WinUI 3 (`windows-reactor`): mỗi lần state đổi, dịch cả cây thành `View`, thư viện tự so theo key.
//! Mỗi nút là một `Border` (kích thước, lề, nền, viền, bo góc) bọc widget bên trong.
//! ponytail: sáng/tối đọc một lần lúc mở; `::placeholder` và kiểu ô mật khẩu theo mặc định của WinUI.

use std::sync::OnceLock;

use windows_reactor::{App as Reactor, *};

use crate::app::{self, App, Ctx};
use crate::node::{Handler, Look, Node, color};

static APP: OnceLock<App> = OnceLock::new();
static DARK: OnceLock<bool> = OnceLock::new();

#[derive(Clone)]
enum Message {
    Changed,
    Click(Handler),
    Input(&'static str, String),
}

struct Window {
    ctx: Ctx,
}

impl Component for Window {
    type Input = ();
    type Message = Message;

    fn create(_input: &(), context: &ComponentContext<Self>) -> Self {
        let changed = context.completion();
        let ctx = app::start(*APP.get().expect("chưa gọi run"), move || {
            let _ = changed.clone().complete(Message::Changed);
        });
        // ponytail: windows-reactor 0.101 chưa có sự kiện đổi cỡ cửa sổ nên WinUI luôn dùng bố cục màn rộng;
        // khi có thì báo bề ngang thật như GTK.
        ctx.resize(1280);
        Self { ctx }
    }

    fn update(&mut self, message: Message, _context: &ComponentContext<Self>) {
        match message {
            Message::Changed => {}
            Message::Click(handler) => self.ctx.current().spawn(handler),
            Message::Input(name, value) => self.ctx.current().input(name, &value),
        }
    }

    fn view(&self, _input: &(), context: &mut ViewContext<Self>) -> View {
        let root = self.ctx.current().render();
        let look = Look(root.style.resolve(dark()));
        let mut screen = Border::new().content(build(&root, &Inherit::default(), Slot::default(), context));
        if let Some(c) = brush(look.get("background-color")) {
            screen = screen.background(c);
        }
        context.window_frame(self.ctx.app().title, ScrollViewer::new().content(screen))
    }
}

fn dark() -> bool {
    *DARK.get_or_init(|| {
        std::process::Command::new("reg")
            .args(["query", r"HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "/v", "AppsUseLightTheme"])
            .output()
            .is_ok_and(|o| String::from_utf8_lossy(&o.stdout).trim_end().ends_with("0x0"))
    })
}

fn brush(css: &str) -> Option<Color> {
    color(css).map(|(a, r, g, b)| Color::argb(a, r, g, b))
}

/// Chữ kế thừa: `TextBlock` của WinUI không nhận màu/cỡ từ `Border` bao ngoài.
#[derive(Clone, Default)]
struct Inherit {
    color: &'static str,
    size: Option<f64>,
    weight: &'static str,
    align: &'static str,
    spacing: Option<f64>,
    struck: bool,
}

impl Inherit {
    fn under(&self, look: &Look) -> Inherit {
        let pick = |own: &'static str, from: &'static str| if own.is_empty() { from } else { own };
        Inherit {
            color: pick(look.get("color"), self.color),
            size: look.px("font-size").or(self.size),
            weight: pick(look.get("font-weight"), self.weight),
            align: pick(look.get("text-align"), self.align),
            spacing: look.px("letter-spacing").or(self.spacing),
            struck: self.struck || look.get("text-decoration-line") == "line-through",
        }
    }
}

/// Chỗ của nút trong cha.
#[derive(Clone, Copy, Default)]
struct Slot {
    column: i32,
    row: bool,
    align: &'static str,
}

fn sides(look: &Look, prefix: &str, suffix: &str) -> Thickness {
    let side = |s: &str| look.px(&format!("{prefix}-{s}{suffix}")).unwrap_or(0.0);
    Thickness::new(side("left"), side("top"), side("right"), side("bottom"))
}

fn text(value: &str, look: &Inherit) -> View {
    let size = look.size.unwrap_or(14.0);
    let mut label = TextBlock::new().text(value).font_size(size).text_wrapping(TextWrapping::Wrap).text_alignment(match look.align {
        "center" => TextAlignment::Center,
        "right" | "end" => TextAlignment::Right,
        _ => TextAlignment::Left,
    });
    if let Some(weight) = match look.weight {
        "bold" => Some(700),
        w => w.parse().ok(),
    }
    .and_then(FontWeight::new)
    {
        label = label.font_weight(weight);
    }
    if let Some(c) = brush(look.color) {
        label = label.foreground(c);
    }
    if let Some(spacing) = look.spacing {
        label = label.character_spacing((spacing * 1000.0 / size) as i32);
    }
    if !look.struck {
        return label.into();
    }
    // reactor chưa có `TextDecorations`: kẻ một đường giữa chữ. ponytail: chỉ đúng với chữ một dòng.
    let line = Border::new().height(1.0).vertical_alignment(VerticalAlignment::Center).background(brush(look.color).unwrap_or(Color::rgb(128, 128, 128)));
    Grid::new().horizontal_alignment(HorizontalAlignment::Left).children((label, line)).into()
}

/// Các con xếp theo `flex-direction`/`gap`. Hàng dùng `Grid`: cột `*` cho con `flex-grow`, còn lại `Auto`.
fn children(node: &Node, look: &Look, inherit: &Inherit, row: bool, context: &mut ViewContext<Window>) -> View {
    let gap = look.px(if row { "column-gap" } else { "row-gap" }).or_else(|| look.px("gap")).unwrap_or(0.0);
    let align = look.get("align-items");
    let mut items: Vec<Node> = node.children.clone();
    // nút/thẻ có `::before`: chữ của nó đứng sau phần tử ảo
    if let Some(value) = &node.text {
        let mut label = Node::new("#text", "#text");
        label.text = Some(value.clone());
        items.push(label);
    }
    let columns: Vec<GridLength> = items
        .iter()
        .map(|c| if Look(c.style.resolve(dark())).grows() { GridLength::STAR } else { GridLength::Auto })
        .collect();
    let views: Vec<KeyedView> = items
        .iter()
        .enumerate()
        .map(|(i, child)| {
            let slot = Slot { column: i as i32, row, align };
            keyed(child.key.clone(), build(child, inherit, slot, context))
        })
        .collect();
    if row {
        Grid::new().columns(columns).column_spacing(gap).keyed_children(views).into()
    } else {
        StackPanel::new().spacing(gap).keyed_children(views).into()
    }
}

fn build(node: &Node, parent: &Inherit, slot: Slot, context: &mut ViewContext<Window>) -> View {
    let look = Look(node.style.resolve(dark()));
    let inherit = parent.under(&look);
    let row = matches!(look.get("display"), "flex" | "inline-flex") && !look.get("flex-direction").starts_with("column");
    let background = brush(look.get("background-color"));
    let edge = brush(look.get("border-top-color"));
    let thickness = if look.get("border-top-style") == "none" { Thickness::uniform(0.0) } else { sides(&look, "border", "-width") };
    let radius = match look.get("border-top-left-radius") {
        "50%" => look.px("width").unwrap_or(0.0) / 2.0,
        _ => look.px("border-top-left-radius").unwrap_or(0.0),
    };
    let padding = sides(&look, "padding", "");

    let mut shell = Border::new().margin(sides(&look, "margin", "")).grid_column(slot.column);
    shell = match (slot.align, slot.row) {
        ("center", true) => shell.vertical_alignment(VerticalAlignment::Center),
        ("center", false) => shell.horizontal_alignment(HorizontalAlignment::Center),
        _ => shell,
    };
    if look.get("display") == "none" {
        return shell.width(0.0).height(0.0).into();
    }
    if let Some(v) = look.px("width") {
        shell = shell.width(v);
    }
    if let Some(v) = look.px("height") {
        shell = shell.height(v);
    }
    if let Some(v) = look.px("max-width") {
        shell = shell.max_width(v);
    }
    if let Some(v) = look.px("min-width") {
        shell = shell.min_width(v);
    }
    if let Some(v) = look.px("min-height") {
        shell = shell.min_height(v);
    }
    if let Some(v) = look.px("opacity") {
        shell = shell.opacity(v);
    }

    match node.tag {
        "img" => {
            let stretch = match look.get("-sui-fit") {
                "contain" => Stretch::Uniform,
                "fill" => Stretch::Fill,
                "none" => Stretch::None,
                _ => Stretch::UniformToFill,
            };
            match Image::new().source_file(&node.value) {
                Ok(picture) if !node.value.is_empty() => shell.content(picture.stretch(stretch)).into(),
                _ => shell.into(),
            }
        }
        "button" => {
            let fill = background.unwrap_or(Color::transparent());
            let line = edge.unwrap_or(Color::transparent());
            let mut resources = ResourceOverrides::new()
                .set("ButtonBorderThemeThickness", thickness)
                .set("ControlCornerRadius", CornerRadius::uniform(radius));
            for state in ["", "PointerOver", "Pressed", "Disabled"] {
                resources = resources.set(format!("ButtonBackground{state}"), fill).set(format!("ButtonBorderBrush{state}"), line);
            }
            let content = children(node, &look, &inherit, row, context);
            let centered = !matches!(inherit.align, "left" | "start") && !row;
            let mut button = Button::new()
                .resource_overrides(resources)
                .padding(padding)
                .horizontal_alignment(HorizontalAlignment::Stretch)
                .vertical_alignment(VerticalAlignment::Stretch)
                .horizontal_content_alignment(if centered { HorizontalAlignment::Center } else { HorizontalAlignment::Left })
                .is_enabled(!node.disabled)
                .content(content);
            if let Some(handler) = &node.on_click {
                button = button.on_click(context.message(Message::Click(handler.clone())));
            }
            shell.content(button).into()
        }
        "a" if node.on_click.is_some() => {
            let content = children(node, &look, &inherit, row, context);
            let mut button = Button::new()
                .padding(padding)
                .is_enabled(!node.disabled)
                .content(content);
            if let Some(handler) = &node.on_click {
                button = button.on_click(context.message(Message::Click(handler.clone())));
            }
            shell.content(button).into()
        }
        "input" | "textarea" => {
            let name = node.bind;
            let changed = context.callback(move |v: std::rc::Rc<str>| match name {
                Some(name) => Message::Input(name, v.to_string()),
                None => Message::Changed,
            });
            if node.password {
                let input = PasswordBox::new().placeholder_text(&node.placeholder).password(&node.value).on_password_changed(changed);
                return shell.content(input).into();
            }
            let mut input = TextBox::new()
                .placeholder_text(&node.placeholder)
                .text(&node.value)
                .padding(padding)
                .corner_radius(radius)
                .border_thickness(thickness)
                .on_text_changed(changed);
            if let Some(c) = background {
                input = input.background(c);
            }
            if let Some(c) = edge {
                input = input.border_brush(c);
            }
            shell.content(input).into()
        }
        _ => {
            let content = match &node.text {
                Some(value) if node.children.is_empty() => text(value, &inherit),
                _ => children(node, &look, &inherit, row, context),
            };
            if let Some(c) = background {
                shell = shell.background(c);
            }
            if let Some(c) = edge {
                shell = shell.border_brush(c).border_thickness(thickness);
            }
            shell.corner_radius(radius).padding(padding).content(content).into()
        }
    }
}

pub fn run(app: App) {
    let _ = APP.set(app);
    Reactor::run_component::<Window>(()).expect("không mở được WinUI (cần Windows App Runtime)");
}

// Trên Windows `copy`/`paste` đi qua PowerShell (native.rs); hai hàm này chỉ để khớp mặt giao diện với bản GTK.
pub(super) fn set_clipboard(_text: &str) -> Result<(), String> {
    Err("Bộ nhớ tạm chưa hỗ trợ.".into())
}

pub(super) fn clipboard() -> Result<String, String> {
    Err("Bộ nhớ tạm chưa hỗ trợ.".into())
}

pub(super) fn pick_file(images: bool) -> Result<std::path::PathBuf, String> {
    let filter = if images { "Ảnh|*.png;*.jpg;*.jpeg;*.gif;*.webp;*.bmp" } else { "Tất cả|*.*" };
    let path = super::powershell::run(super::powershell::PICK, &[("SAOLA_FILTER", filter)])?;
    if path.is_empty() { Err("Đã hủy.".into()) } else { Ok(path.into()) }
}
