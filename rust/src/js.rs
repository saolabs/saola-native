//! Ngữ nghĩa JS tối thiểu mà biểu thức trong `.sao` cần, trên `serde_json::Value`.

use serde_json::{Value, json};

pub fn truthy(v: &Value) -> bool {
    match v {
        Value::Null => false,
        Value::Bool(b) => *b,
        Value::Number(n) => n.as_f64().is_some_and(|n| n != 0.0 && !n.is_nan()),
        Value::String(s) => !s.is_empty(),
        Value::Array(_) | Value::Object(_) => true,
    }
}

pub fn num(v: &Value) -> f64 {
    match v {
        Value::Null => 0.0,
        Value::Bool(b) => *b as u8 as f64,
        Value::Number(n) => n.as_f64().unwrap_or(f64::NAN),
        Value::String(s) if s.trim().is_empty() => 0.0,
        Value::String(s) => s.trim().parse().unwrap_or(f64::NAN),
        _ => f64::NAN,
    }
}

/// Số nguyên in không có `.0`, như JS.
pub fn number(n: f64) -> Value {
    if n.fract() == 0.0 && n.abs() < 9e15 { json!(n as i64) } else { json!(n) }
}

/// `String(v)`; `null` hiện rỗng (cách template của Saola in).
pub fn text(v: &Value) -> String {
    match v {
        Value::Null => String::new(),
        Value::String(s) => s.clone(),
        Value::Number(n) => text_number(n.as_f64().unwrap_or(f64::NAN)),
        Value::Array(a) => a.iter().map(text).collect::<Vec<_>>().join(","),
        other => other.to_string(),
    }
}

fn text_number(n: f64) -> String {
    if n.fract() == 0.0 && n.abs() < 9e15 { format!("{}", n as i64) } else { n.to_string() }
}

pub fn concat(parts: &[Value]) -> Value {
    json!(parts.iter().map(text).collect::<String>())
}

pub fn add(a: &Value, b: &Value) -> Value {
    if a.is_string() || b.is_string() || a.is_array() || b.is_array() {
        concat(&[a.clone(), b.clone()])
    } else {
        number(num(a) + num(b))
    }
}

/// `==` và `===` (số khác kiểu biểu diễn vẫn bằng nhau).
pub fn eq(a: &Value, b: &Value) -> bool {
    match (a, b) {
        (Value::Number(_), Value::Number(_)) => num(a) == num(b),
        _ => a == b,
    }
}

pub fn less(a: &Value, b: &Value) -> bool {
    match (a, b) {
        (Value::String(a), Value::String(b)) => a < b,
        _ => num(a) < num(b),
    }
}

pub fn get(v: &Value, key: &str) -> Value {
    match v {
        Value::Array(a) if key == "length" => json!(a.len()),
        Value::String(s) if key == "length" => json!(s.encode_utf16().count()),
        Value::Object(o) => o.get(key).cloned().unwrap_or(Value::Null),
        _ => Value::Null,
    }
}

pub fn at(v: &Value, key: &Value) -> Value {
    match v {
        Value::Array(a) => a.get(num(key) as usize).cloned().unwrap_or(Value::Null),
        _ => get(v, &text(key)),
    }
}

pub fn array(v: &Value) -> Vec<Value> {
    v.as_array().cloned().unwrap_or_default()
}

pub fn object(pairs: Vec<(String, Value)>) -> Value {
    Value::Object(pairs.into_iter().collect())
}

pub fn filter(v: &Value, f: impl Fn(Value) -> Value) -> Value {
    Value::Array(array(v).into_iter().filter(|x| truthy(&f(x.clone()))).collect())
}

pub fn map(v: &Value, f: impl Fn(Value) -> Value) -> Value {
    Value::Array(array(v).into_iter().map(f).collect())
}

pub fn find(v: &Value, f: impl Fn(Value) -> Value) -> Value {
    array(v).into_iter().find(|x| truthy(&f(x.clone()))).unwrap_or(Value::Null)
}

pub fn some(v: &Value, f: impl Fn(Value) -> Value) -> Value {
    json!(array(v).into_iter().any(|x| truthy(&f(x))))
}

pub fn every(v: &Value, f: impl Fn(Value) -> Value) -> Value {
    json!(array(v).into_iter().all(|x| truthy(&f(x))))
}

pub fn includes(v: &Value, item: &Value) -> Value {
    match v {
        Value::Array(a) => json!(a.iter().any(|x| eq(x, item))),
        _ => json!(text(v).contains(&text(item))),
    }
}

pub fn join(v: &Value, sep: &Value) -> Value {
    json!(array(v).iter().map(text).collect::<Vec<_>>().join(&text(sep)))
}

pub fn trim(v: &Value) -> Value {
    json!(text(v).trim())
}

pub fn lower(v: &Value) -> Value {
    json!(text(v).to_lowercase())
}

pub fn upper(v: &Value) -> Value {
    json!(text(v).to_uppercase())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn follows_js() {
        assert!(!truthy(&json!("")) && truthy(&json!([])) && !truthy(&json!(0)));
        assert_eq!(add(&json!(1), &json!(2)), json!(3));
        assert_eq!(add(&json!("a"), &json!(2)), json!("a2"));
        assert_eq!(text(&json!(2.0)), "2");
        assert_eq!(get(&json!("việc"), "length"), json!(4));
        assert!(eq(&json!(1), &json!(1.0)));
    }
}
