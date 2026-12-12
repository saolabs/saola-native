//! `App.Router`, `App.API.getHttpService()`, `App.Auth` và state của màn đang hiện.
//!
//! Script chạy như trong JS: một lúc chỉ một hàm chạy ("gậy tiếp sức"), gậy được nhả khi chờ mạng. Nhờ vậy
//! `if (busy) return; setBusy(true)` đúng như trên web mà thân hàm vẫn là mã Rust chặn, tuần tự.
//! ponytail: token chỉ nằm trong RAM (`restore` chỉ đúng khi app chưa tắt); kho khoá OS qua `saola-native` khi cần.
//! ponytail: `push`/`go` thay màn như `replace`, chưa có ngăn xếp quay lại.

use std::cell::Cell;
use std::collections::HashMap;
use std::io::{BufRead, BufReader};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::Duration;

use serde_json::{Value, json};

use crate::js;
use crate::node::{Handler, Node};

#[derive(Clone, Copy)]
pub struct Screen {
    pub title: &'static str,
    pub init: fn(&Ctx),
    pub render: fn(&Ctx) -> Node,
    pub mounted: Option<fn(&Ctx)>,
    pub unmounted: Option<fn(&Ctx)>,
}

/// Phần mã sinh ra khai báo cho cả app.
#[derive(Clone, Copy)]
pub struct App {
    pub id: &'static str,
    pub title: &'static str,
    pub api_url: &'static str,
    /// (tên route, đường dẫn)
    pub routes: &'static [(&'static str, &'static str)],
    pub initial: &'static str,
    pub screen: fn(&str) -> Option<Screen>,
}

struct Page {
    screen: Screen,
    state: Mutex<HashMap<&'static str, Value>>,
    alive: AtomicBool,
}

struct Tokens {
    access: String,
    refresh: String,
    user: Value,
}

struct Core {
    app: App,
    api: String,
    page: Mutex<Option<Arc<Page>>>,
    tokens: Mutex<Option<Tokens>>,
    baton: (Mutex<bool>, Condvar),
    notify: Box<dyn Fn() + Send + Sync>,
    http: ureq::Agent,
    stream: ureq::Agent,
}

thread_local!(static HOLDING: Cell<bool> = const { Cell::new(false) });

#[derive(Clone)]
pub struct Ctx {
    core: Arc<Core>,
    page: Arc<Page>,
}

fn agent(timeout: Option<Duration>) -> ureq::Agent {
    ureq::Agent::from(
        ureq::Agent::config_builder()
            .http_status_as_error(false)
            .tls_config(
                ureq::tls::TlsConfig::builder()
                    .provider(ureq::tls::TlsProvider::NativeTls)
                    .root_certs(ureq::tls::RootCerts::PlatformVerifier)
                    .build(),
            )
            .timeout_connect(Some(Duration::from_secs(5)))
            .timeout_global(timeout)
            .build(),
    )
}

fn new_page(screen: Screen) -> Arc<Page> {
    Arc::new(Page { screen, state: Mutex::default(), alive: AtomicBool::new(true) })
}

/// Mở app ở route đầu tiên. `notify` được gọi (từ luồng bất kỳ) mỗi khi cần vẽ lại.
pub fn start(app: App, notify: impl Fn() + Send + Sync + 'static) -> Ctx {
    let screen = (app.screen)(app.initial).expect("route đầu tiên không có màn hình");
    let core = Arc::new(Core {
        app,
        api: std::env::var("SAOLA_API_URL")
            // `saola:build` nạp apiUrl của đích vào lúc biên dịch
            .unwrap_or_else(|_| option_env!("SAOLA_BUILD_API_URL").unwrap_or(app.api_url).into()),
        page: Mutex::default(),
        tokens: Mutex::default(),
        baton: (Mutex::new(false), Condvar::new()),
        notify: Box::new(notify),
        http: agent(Some(Duration::from_secs(15))),
        stream: agent(None),
    });
    Ctx { core, page: new_page(screen) }.open()
}

impl Ctx {
    fn open(self) -> Ctx {
        (self.page.screen.init)(&self);
        *self.core.page.lock().unwrap() = Some(self.page.clone());
        (self.core.notify)();
        if let Some(mounted) = self.page.screen.mounted {
            self.spawn(Arc::new(move |c: &Ctx| mounted(c)));
        }
        self
    }

    /// Ngữ cảnh của màn đang hiện (bộ dựng gọi trước mỗi lần vẽ).
    pub fn current(&self) -> Ctx {
        let page = self.core.page.lock().unwrap().clone().expect("chưa có màn hình");
        Ctx { core: self.core.clone(), page }
    }

    pub fn app(&self) -> App {
        self.core.app
    }

    pub fn render(&self) -> Node {
        (self.page.screen.render)(self)
    }

    /// Chạy một handler của script trên luồng riêng, giữ gậy.
    pub fn spawn(&self, handler: Handler) {
        let ctx = self.clone();
        std::thread::spawn(move || {
            ctx.take();
            handler(&ctx);
            ctx.drop_baton();
        });
    }

    fn take(&self) {
        let (lock, free) = &self.core.baton;
        let mut held = lock.lock().unwrap();
        while *held {
            held = free.wait(held).unwrap();
        }
        *held = true;
        HOLDING.set(true);
    }

    fn drop_baton(&self) {
        let (lock, free) = &self.core.baton;
        *lock.lock().unwrap() = false;
        HOLDING.set(false);
        free.notify_one();
    }

    /// `await`: nhả gậy trong lúc chờ để hàm khác chạy.
    fn waiting<T>(&self, work: impl FnOnce() -> T) -> T {
        let held = HOLDING.get();
        if held {
            self.drop_baton();
        }
        let out = work();
        if held {
            self.take();
        }
        out
    }

    // ───── state ─────

    pub fn get(&self, name: &str) -> Value {
        self.page.state.lock().unwrap().get(name).cloned().unwrap_or(Value::Null)
    }

    pub fn set(&self, name: &'static str, value: Value) {
        self.page.state.lock().unwrap().insert(name, value);
        (self.core.notify)();
    }

    /// Ô nhập `@bind` ghi vào: không vẽ lại (widget đã đúng).
    pub fn input(&self, name: &'static str, value: &str) {
        self.page.state.lock().unwrap().insert(name, json!(value));
    }

    // ───── App.Router ─────

    pub fn href(&self, name: &Value, params: &Value) -> Value {
        let name = js::text(name);
        let mut path = self.core.app.routes.iter().find(|(n, _)| *n == name).map(|(_, p)| (*p).to_owned()).unwrap_or_default();
        if let Some(params) = params.as_object() {
            for (key, value) in params {
                path = path.replace(&format!("{{{key}}}"), &js::text(value));
            }
        }
        json!(format!("{}{path}", self.core.api))
    }

    pub fn navigate(&self, name: &Value) {
        let name = js::text(name);
        let Some(screen) = (self.core.app.screen)(&name) else {
            eprintln!("saola: route `{name}` không có màn hình");
            return;
        };
        self.page.alive.store(false, Ordering::SeqCst);
        if let Some(unmounted) = self.page.screen.unmounted {
            unmounted(self);
        }
        Ctx { core: self.core.clone(), page: new_page(screen) }.open();
    }

    // ───── App.API.getHttpService() ─────

    /// Trả `{ data, status }`; mã ngoài 2xx hoặc lỗi mạng là ngoại lệ (rơi vào `catch`).
    pub fn request(&self, method: &Value, url: &Value, body: &Value) -> Result<Value, Value> {
        let (method, url) = (js::text(method).to_uppercase(), js::text(url));
        self.waiting(|| {
            let access = self.access();
            let (mut status, mut data) = self.send(&method, &url, body, access.as_deref())?;
            if status == 401
                && let Some(stale) = &access
            {
                self.refresh(stale)?;
                (status, data) = self.send(&method, &url, body, self.access().as_deref())?;
            }
            let response = json!({ "data": data, "status": status });
            if (200..300).contains(&status) { Ok(response) } else { Err(response) }
        })
    }

    fn send(&self, method: &str, url: &str, body: &Value, token: Option<&str>) -> Result<(u16, Value), Value> {
        let fail = |e: ureq::Error| json!({ "message": e.to_string() });
        let mut builder = ureq::http::Request::builder().method(method).uri(url).header("accept", "application/json");
        // token chỉ đi tới máy chủ API của app
        if let Some(token) = token.filter(|_| url.starts_with(&self.core.api)) {
            builder = builder.header("authorization", format!("Bearer {token}"));
        }
        let response = if body.is_null() {
            builder.body(()).map(|r| self.core.http.run(r))
        } else {
            builder.header("content-type", "application/json").body(body.to_string()).map(|r| self.core.http.run(r))
        };
        let mut response = response.map_err(|e| json!({ "message": e.to_string() }))?.map_err(fail)?;
        let status = response.status().as_u16();
        let text = response.body_mut().read_to_string().map_err(fail)?;
        Ok((status, serde_json::from_str(&text).unwrap_or(Value::Null)))
    }

    /// SSE: gọi `show` với dữ liệu mỗi sự kiện, tự nối lại, dừng khi rời màn.
    pub fn listen(&self, url: &Value, show: fn(&Ctx, Value)) {
        let ctx = self.clone();
        let url = js::text(url);
        std::thread::spawn(move || {
            let alive = || ctx.page.alive.load(Ordering::SeqCst);
            let mut wait = 1;
            while alive() {
                let access = ctx.access().unwrap_or_default();
                let response = ctx
                    .core
                    .stream
                    .get(&url)
                    .header("accept", "text/event-stream")
                    .header("authorization", &format!("Bearer {access}"))
                    .call();
                match response {
                    Ok(res) if res.status() == 200 => {
                        for line in BufReader::new(res.into_body().into_reader()).lines() {
                            let Ok(line) = line else { break };
                            if !alive() {
                                return;
                            }
                            if let Some(Ok(data)) = line.strip_prefix("data:").map(|d| serde_json::from_str::<Value>(d.trim())) {
                                wait = 1;
                                ctx.take();
                                show(&ctx, data);
                                ctx.drop_baton();
                            }
                        }
                    }
                    Ok(res) if res.status() == 401 && ctx.refresh(&access).is_err() => return,
                    _ => {}
                }
                std::thread::sleep(Duration::from_secs(wait));
                wait = (wait * 2).min(15);
            }
        });
    }

    // ───── App.Auth ─────

    fn api_url(&self, route: &str) -> Value {
        self.href(&json!(route), &Value::Null)
    }

    fn access(&self) -> Option<String> {
        self.core.tokens.lock().unwrap().as_ref().map(|t| t.access.clone())
    }

    pub fn auth_user(&self) -> Value {
        self.core.tokens.lock().unwrap().as_ref().map_or(Value::Null, |t| t.user.clone())
    }

    pub fn auth_restore(&self) -> Result<Value, Value> {
        Ok(json!(self.access().is_some()))
    }

    pub fn auth_sign_in(&self, email: &Value, password: &Value) -> Result<Value, Value> {
        let body = json!({ "email": email, "password": password, "device_name": "desktop" });
        let data = self.request(&json!("POST"), &self.api_url("api.auth.token.issue"), &body)?["data"].take();
        let auth = &data["auth"];
        let user = auth["guards"][auth["defaultGuard"].as_str().unwrap_or_default()]["user"].clone();
        let (Some(access), Some(refresh)) = (data["token"].as_str(), data["refresh_token"].as_str()) else {
            return Err(json!({ "message": "máy chủ không trả token" }));
        };
        *self.core.tokens.lock().unwrap() = Some(Tokens { access: access.into(), refresh: refresh.into(), user: user.clone() });
        Ok(user)
    }

    pub fn auth_sign_out(&self) -> Result<Value, Value> {
        let _ = self.request(&json!("DELETE"), &self.api_url("api.auth.token.revoke"), &Value::Null);
        *self.core.tokens.lock().unwrap() = None;
        (self.core.notify)();
        Ok(Value::Null)
    }

    /// Đổi refresh token một lần. Giữ khoá suốt lượt gọi: dùng lại token cũ sẽ bị server thu hồi cả phiên.
    fn refresh(&self, stale: &str) -> Result<(), Value> {
        let url = js::text(&self.api_url("api.auth.token.refresh"));
        let mut tokens = self.core.tokens.lock().unwrap();
        let Some(current) = tokens.as_mut() else { return Err(json!({ "status": 401 })) };
        if current.access != stale {
            return Ok(()); // luồng khác vừa đổi xong
        }
        let body = json!({ "refresh_token": current.refresh });
        let (status, data) = self.send("POST", &url, &body, None)?;
        match (data["token"].as_str(), data["refresh_token"].as_str()) {
            (Some(access), Some(refresh)) if status == 200 => {
                current.access = access.into();
                current.refresh = refresh.into();
                Ok(())
            }
            _ => {
                if status == 401 {
                    *tokens = None;
                }
                Err(json!({ "status": status }))
            }
        }
    }
}
