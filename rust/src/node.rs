//! Cây giao diện do mã sinh ra mỗi lần vẽ. Bộ dựng (GTK/WinUI) so với cây cũ theo `key` rồi sửa widget thật.

use std::sync::Arc;

use crate::app::Ctx;

pub type Handler = Arc<dyn Fn(&Ctx) + Send + Sync>;

#[derive(Clone, Copy, PartialEq)]
enum When {
    Both,
    Light,
    Dark,
}

/// Khai báo CSS đã qua cascade lúc biên dịch; mục sau đè mục trước.
#[derive(Clone, Default)]
pub struct Style(Vec<(&'static str, When, &'static str)>);

impl Style {
    pub fn set(&mut self, prop: &'static str, value: &'static str) {
        self.0.push((prop, When::Both, value));
    }

    pub fn light(&mut self, prop: &'static str, value: &'static str) {
        self.0.push((prop, When::Light, value));
    }

    pub fn dark(&mut self, prop: &'static str, value: &'static str) {
        self.0.push((prop, When::Dark, value));
    }

    /// Giá trị đang hiệu lực của mỗi thuộc tính, theo thứ tự khai báo lần đầu.
    pub fn resolve(&self, dark: bool) -> Vec<(&'static str, &'static str)> {
        let skip = if dark { When::Light } else { When::Dark };
        let mut out: Vec<(&str, &str)> = Vec::new();
        for (prop, when, value) in &self.0 {
            if *when == skip {
                continue;
            }
            match out.iter_mut().find(|(p, _)| p == prop) {
                Some(slot) => slot.1 = value,
                None => out.push((prop, value)),
            }
        }
        out
    }
}

#[derive(Clone, Default)]
pub struct Node {
    pub tag: &'static str,
    pub key: String,
    pub text: Option<String>,
    pub style: Style,
    pub placeholder: String,
    /// Giá trị ô nhập.
    pub value: String,
    /// `@bind(tên)`: chữ gõ vào ghi thẳng vào state này.
    pub bind: Option<&'static str>,
    pub password: bool,
    pub disabled: bool,
    pub on_click: Option<Handler>,
    pub children: Vec<Node>,
}

impl Node {
    pub fn new(tag: &'static str, key: impl Into<String>) -> Node {
        Node { tag, key: key.into(), ..Node::default() }
    }
}

/// Giá trị CSS đang hiệu lực của một phần tử, cho bộ dựng widget.
pub struct Look(pub Vec<(&'static str, &'static str)>);

impl Look {
    pub fn get(&self, prop: &str) -> &'static str {
        self.0.iter().find(|(p, _)| *p == prop).map_or("", |(_, v)| v)
    }

    /// `px`, số trần; `rem`/`em` tính theo cỡ chữ gốc 15px.
    pub fn px(&self, prop: &str) -> Option<f64> {
        let v = self.get(prop);
        let (number, scale) = match (v.strip_suffix("px"), v.strip_suffix("rem"), v.strip_suffix("em")) {
            (Some(n), ..) => (n, 1.0),
            (_, Some(n), _) | (.., Some(n)) => (n, 15.0),
            _ => (v, 1.0),
        };
        number.parse::<f64>().ok().map(|n| n * scale)
    }

    pub fn grows(&self) -> bool {
        self.px("flex-grow").is_some_and(|g| g > 0.0)
    }
}

/// Màu CSS → (a, r, g, b): `#rgb[a]`, `#rrggbb[aa]`, `rgb()/rgba()`, `transparent`, `white`, `black`.
/// ponytail: chưa có `hsl()` và bảng tên màu đầy đủ; thêm khi CSS dự án dùng tới.
pub fn color(css: &str) -> Option<(u8, u8, u8, u8)> {
    let css = css.trim();
    match css {
        "transparent" => return Some((0, 0, 0, 0)),
        "white" => return Some((255, 255, 255, 255)),
        "black" => return Some((255, 0, 0, 0)),
        _ => {}
    }
    if let Some(hex) = css.strip_prefix('#') {
        if !hex.bytes().all(|b| b.is_ascii_hexdigit()) {
            return None;
        }
        let hex: String = if hex.len() <= 4 { hex.chars().flat_map(|c| [c, c]).collect() } else { hex.into() };
        let byte = |i: usize| hex.get(i..i + 2).and_then(|b| u8::from_str_radix(b, 16).ok());
        let alpha = if hex.len() == 8 { byte(6)? } else { 255 };
        return matches!(hex.len(), 6 | 8).then_some((alpha, byte(0)?, byte(2)?, byte(4)?));
    }
    let inner = css.strip_prefix("rgba(").or_else(|| css.strip_prefix("rgb("))?.strip_suffix(')')?;
    let parts: Vec<f64> = inner.split([',', ' ', '/']).filter(|p| !p.is_empty()).map(|p| p.parse().ok()).collect::<Option<_>>()?;
    let [r, g, b, ref rest @ ..] = parts[..] else { return None };
    let alpha = rest.first().map_or(1.0, |a| *a);
    Some(((alpha * 255.0).round() as u8, r as u8, g as u8, b as u8))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_css_values() {
        assert_eq!(color("#0d9488"), Some((255, 13, 148, 136)));
        assert_eq!(color("#fff"), Some((255, 255, 255, 255)));
        assert_eq!(color("rgba(0, 0, 0, 0.5)"), Some((128, 0, 0, 0)));
        assert_eq!(color("#zzz"), None);
        let look = Look(vec![("width", "2em"), ("flex-grow", "1")]);
        assert_eq!((look.px("width"), look.grows()), (Some(30.0), true));
    }
}
