# Changelog

## 0.4.20 - 2027-01-02

- Thêm (iOS/macOS/Android): `saolaScrollX(min:)` cho bảng có `min-width` trong hộp cuộn ngang: nội dung rộng ít nhất bằng mức đó, hộp rộng hơn thì lấp đầy.
- Thêm (iOS/macOS): `saolaWidth(_:min:)` cho `width: N%`, tính theo hộp cha.
- Thêm (Android): `saolaAutoHeight()` để cột tự cao theo nội dung vẫn giữ con `flex: 1`.

## 0.4.19 - 2027-01-01

- Sửa (iOS/macOS/Android): máy chủ bỏ phiên đã lưu (đổi mật khẩu, đăng xuất mọi thiết bị) thì lời gọi đọc được gửi lại như khách. Trước đây app mở ra thiếu dữ liệu công khai và báo «Unauthorized» tới khi mở lại. Lời gọi ghi vẫn báo 401.
- Sửa (iOS/macOS/Android): `fetch` trong tệp `.ts` gặp 401 thì đổi token rồi gửi lại một lần, như `App.Http`.
- Sửa (iOS 26+): chuyển sang màn thuộc tab khác ngay khi một bảng của hệ thống đang đóng (đăng nhập Google, chọn tệp) không còn ra màn trống. Thanh tab chờ bảng đóng xong rồi mới dời nội dung.

## 0.4.18 - 2027-01-01

- Sửa (iOS/macOS): tiêu đề trong `data-native-markdown` dùng cùng họ phông với đoạn văn quanh nó; trước đây luôn là phông hệ thống. Cỡ tính theo cỡ chữ của đoạn văn: `#` 1,45 lần, `##` 1,25, `###` 1,08, cấp nhỏ hơn bằng đoạn văn; tiêu đề dài hơn một dòng không còn thưa theo dãn dòng của đoạn văn. Trước iOS 26/macOS 26, SwiftUI không cho phóng cỡ phông sẵn có, nên tiêu đề bằng cỡ đoạn văn và chỉ đậm hơn.
- Sửa (Android): tiêu đề trong `data-native-markdown` cũng tính theo cỡ và phông của đoạn văn quanh nó, cùng các tỉ lệ trên. Trước đây `##` trở xuống luôn là 16sp và giãn chữ theo kiểu Material.

## 0.4.17 - 2027-01-01

- Bảo mật (iOS/macOS/Android): `App.Auth.oauth` tạo một `state` bí mật cho mỗi lượt, gửi kèm route bắt đầu và lúc đổi vé, như bản Tauri. Máy chủ lưu `state` cùng vé thì vé bị app khác khai trùng scheme bắt được không mở được phiên.

## 0.4.16 - 2026-12-31

- Thêm (iOS 26+): `SaolaRoot` bọc `NavigationStack` trong `UITabBarController` gốc của hệ thống (`SaolaNativeTabHost`, `SaolaTabBarState`), giữ một thanh tab xuyên suốt các lần chuyển route (`SaolaRouter.replace`) để hiệu ứng giọt nước kính lỏng (Liquid Glass) chạy mượt.

## 0.4.15 - 2026-12-31

- Sửa (iOS/macOS/Android): liên kết tới trang của context khác trên cùng site (giới thiệu, điều khoản, chính sách) mở bằng trình duyệt, thay vì ra màn «Tính năng này chưa có trên ứng dụng».
- Sửa (iOS/macOS/Android): hai context có cùng đường dẫn thì liên kết mở màn của app.

## 0.4.14 - 2026-12-29

- Thêm (iOS/macOS/Android): tệp `.ts` nhập được `href`, `go`, `text`, `trans` từ `@saolabs/client`, cùng hàm của `App.Router` và `App.Helper`.

## 0.4.13 - 2026-12-29

- Thêm (iOS/macOS/Android): `data-native-markdown` vẽ công thức LaTeX, nhận cùng cú pháp với bản web (`\(…\)`, `$…$`, `\[…\]`, `$$…$$`): phân số, căn, chỉ số, tích phân, tổng, giới hạn, ma trận, `cases`, `aligned`, dấu mũ, khung. Trước đây hiện nguyên mã như `17 \times 23`. Công thức riêng dòng quá rộng thì cuộn ngang; lệnh chưa hỗ trợ hiện tên lệnh. Không thêm thư viện ngoài.
- Sửa (Android): bảng Markdown hiện thành bảng thay vì các dòng `| a | b |` thô.
- Sửa (iOS/macOS/Android): dấu `|` trong công thức ở ô bảng, như `\(\ln|x|\)`, không còn cắt ô làm đôi.
- Sửa (iOS/macOS/Android): liên kết tới đúng trang đang mở nay tải lại trang tại chỗ, như trình duyệt. Trước đây `<a href>` đẩy thêm một màn trùng (hiện nút quay lại), còn mục điều hướng (`replace`) bấm vào không thấy gì.
- Sửa (Android): phần giao diện vẽ trước khi `__site`/`App.shared` về từ máy chủ nay được vẽ lại. Trước đây logo và tên website trong ngăn kéo có thể trống tới lần mở app sau.

## 0.4.12 - 2026-12-28

- Liên kết tới route `api` (tải tệp, xuất dữ liệu) nay tải tệp về kèm phiên đăng nhập rồi mở, thay vì ra màn «Tính năng này chưa có trên ứng dụng» hoặc trình duyệt ngoài app (không có phiên nên bị từ chối). iOS: xem ngay trong app, lưu hoặc chia sẻ từ màn xem. Android: tệp máy chủ trả `attachment` vào thư mục Tải xuống (Android 10 trở lên) rồi mở bằng app xem được nó. macOS: hỏi chỗ lưu. Tải lỗi thì hiện lý do máy chủ trả.
- Sửa (Swift): `App.Http.download` gặp token hết hạn thì làm mới rồi tải lại, như các lời gọi khác; trước đây báo lỗi dù đã làm mới xong.

## 0.4.11 - 2026-12-27

- Sửa (iOS/Android): lớp phủ kín màn (`position: fixed` neo cả bốn mép, như hộp thoại) mở ra thì bàn phím của ô phía sau đóng lại; trước đây bàn phím ở lại và che mất nút của hộp.
- Sửa (Android): viền một cạnh (`border-bottom`…) của phần tử có nền không còn bị chính nền đó che mất.
- Thêm (Android): `SaolaCheckbox` nhận `onCheckedChange = null`: ô chỉ để vẽ khi cả `<label>` bọc nó đã là vùng chạm.

## 0.4.10 - 2026-12-27

- Sửa (iOS): ô nhiều dòng đã cao tối đa thì dòng đang gõ bị cắt chân chữ ở mép ô.

## 0.4.9 - 2026-12-27

- Sửa (iOS): tin dài ở ô chat (`data-native-enter="submit"`) đẩy nút gửi xuống sau bàn phím. Vùng cuộn nay chạy theo con trỏ mà vẫn giữ đáy form trong tầm nhìn.

## 0.4.8 - 2026-12-27

- `SaolaField`: ô chữ không `@bind` tự giữ chữ người dùng gõ, như ô của trình duyệt; giá trị trong view đổi thì theo giá trị mới. Mã do
  compiler mới sinh cần bản này.
- `SaolaFormScope`, `SaolaFormValue`: `event.currentTarget` của `<form @submit(f(event))>` nay là form thật trên native: `new FormData(form)` đọc
  đủ các ô có `name` (đọc lúc gửi, nên bấm Return vẫn lấy đúng chữ bàn phím vừa chốt), `form.reset()`, `closest('form')`, `instanceof HTMLFormElement`.
- Sửa: `Object.fromEntries(new FormData(…))` và `for…of` trên `FormData` báo "object is not iterable".
- Sửa (iOS): bàn phím che nửa dưới hộp thoại `position: fixed`. Phần tử fixed cao kín màn nay co lại trên bàn phím như Android; thanh neo một mép vẫn để bàn phím phủ lên.
- Swift: `SaolaTextArea`: ô nhiều dòng cho `<textarea>`, cao theo chữ rồi cuộn bên trong. Return của bàn phím rời xuống dòng và gõ tiếp được; `TextField(axis: .vertical)` coi đó là gửi rồi rời ô. Mã do compiler mới sinh cần bản này.
- Swift: `saolaFitHeight()`: `max-height` theo `vh`/`dvh`: cao theo nội dung nhưng không quá khoảng còn thấy. Mã do compiler mới sinh cần bản này.
- Swift: `SaolaTextInput(…, onEnter:)`; Kotlin: `SaolaTextField(multiline = true, onSubmit = …)`: ô chat `data-native-enter="submit"`: Enter của bàn phím rời gửi, Shift+Enter xuống dòng, Return của bàn phím màn hình vẫn xuống dòng.
- Sửa (Android): Shift+Enter của bàn phím rời không xuống dòng trong ô nhiều dòng.
- Sửa (iOS): `<textarea>` cao dần trong trang hay hộp thoại cuộn được thì con trỏ trôi khỏi màn. Vùng cuộn bên ngoài nay chạy theo dòng đang gõ như trình duyệt.
- Sửa (iOS): chữ gõ vào ô cao trong hộp thoại lọt sang ô chữ của trang nằm phía sau nó (có từ 0.4.7).

## 0.4.7 - 2026-12-27

- Sửa (iOS): vừa chuyển sang ô khác rồi gõ ngay thì chữ lọt sang ô vừa rời, kể cả mật khẩu lọt sang ô email. `SaolaTextInput` nay chỉ nhận chữ của đúng ô nó bọc.
- Swift: `saolaMaxWidth(_:)`: trần bề ngang cho phần tử ôm nội dung, như `max-width` của CSS. Mã do compiler mới sinh cần bản này.
- Kotlin: `SaolaFixed(…)` đặt nội dung lên lớp phủ của `SaolaShell` cho `position: fixed`, co theo bàn phím. Mã do compiler mới sinh cần bản này.
- Kotlin: `SaolaTextField(multiline = true)` cho `<textarea>`: tự cao theo chữ tới 45% khoảng còn thấy rồi cuộn bên trong, trang cuộn theo con trỏ khi gõ.
- Kotlin: `SaolaCheckbox`: ô tích theo cỡ CSS, như `SaolaCheckboxStyle` của SwiftUI.
- Sửa (Android): app gán chữ mới cho ô đang gõ thì con trỏ về cuối thay vì kẹt ở chỗ cũ.
- Sửa (Android): hàng flex một dòng có `min-height` căn `align-items` theo cả chiều cao hàng.
- Swift: `saolaFixed(enabled:)`: ghim theo điều kiện.

## 0.4.6 - 2026-12-26

- Sửa (iOS): `SaolaTextInput` còn để mất một chữ ở giữa khi gõ rất nhanh lúc máy bận: lượt vẽ đang dở ghi chữ cũ đè lên ô trước khi phím bị sót được gán lại. Nay gán ngay khi UIKit báo nên lượt vẽ dùng chữ mới. Lớp này dùng được ngoài view sinh từ `.sao` (saola-ui dùng chung).

## 0.4.5 - 2026-12-26

- iOS: `SaolaTextInput` bọc ô chữ của view sinh từ `.sao` để không mất phím khi gõ nhanh: SwiftUI bỏ sót phím tới giữa lúc đang vẽ, phím cuối bị sót thì mất khi rời ô.

## 0.4.4 - 2026-12-24

- Sửa: đăng nhập xong, màn dùng `__auth__` có thể mất phần dành cho người dùng cho tới khi mở lại app. Route trang chỉ đọc phiên cookie nên trả "khách" cho app dùng Bearer; app còn token thì nay bỏ qua ảnh chụp khách đó — Swift, Kotlin.

## 0.4.3 - 2026-12-22

- Swift: `saolaLinkText(_:href:color:underline:)`: liên kết trong đoạn chữ có thể đổi màu và bỏ gạch chân theo CSS của thẻ `<a>`; không truyền thì giữ kiểu liên kết của hệ thống.
- Lỗi của `App.Http`/`App.Auth` có `error.response = { status, statusCode, data, headers }` như web (`data` là thân trả về, nên `error.response.data.errors` cho lỗi từng field); `error.status` và `error.body` giữ nguyên — Swift, Kotlin.
- `App.Http.download(url, tên)`: tải tệp về kho tệp của app (Bearer cho URL của `apiURL`, làm mới token khi 401) — Swift, Kotlin.
- Âm thanh: `playAudio(tên, từGiây?)`, `pauseAudio`, `stopAudio`, `audioStatus` (`playing`, `position`, `duration`) — Swift, Kotlin; iOS đặt phiên âm thanh sang phát.
- `App.Auth.oauth(routeBắtĐầu, routeĐổiVé, scheme, query?)`: đăng nhập bên thứ ba bằng bảng đăng nhập của hệ thống (`ASWebAuthenticationSession` trên iOS/macOS; trình duyệt hệ thống + liên kết sâu của scheme app trên Android, Activity phải `singleTask`); vé một lần đổi lấy phiên.
- `App.Http.request(method, url, body)` dùng được cả trong mã chạy trên runtime JavaScript (Swift, Kotlin); trước đây báo «request is not a function».
- `App.Native.info()` trả thêm `uuid` (mã mới mỗi lần gọi), `timezone` (tên IANA của máy) và `today` (`YYYY-MM-DD` giờ máy) trên Android và iOS.
- Ngôn ngữ người dùng chọn (`setLocale`) được nhớ qua lần mở app sau (Swift, Kotlin).
- Android: runtime JavaScript (`JSVal`, `JS2`, thư viện chuẩn, Promise, hẹn giờ) và cầu nối view (`JSBridge`, `JSScript`, `App.*`) cho mã TS do compiler sinh ra.
- Android: `SaolaMissingScreen` cho route chưa có màn (quay lại / mở trên web) thay dòng chữ kỹ thuật; `SaolaRouter.home()`; ô chạm giữa hàng `SaolaFlexRow`/`SaolaWrapRow` có thể căn giữa (`center`). Mã do compiler mới sinh cần bản này.
- Android: `SaolaIcon` (biểu tượng từ `<symbol>` của dự án), `SaolaSelect`/`SaolaOption`, `SaolaImage` tải được ảnh từ máy chủ.
- Android: `fetch`, `Response`, `Headers`, `FormData`, `URLSearchParams` cho mã TS (chưa đọc luồng, chưa huỷ bằng `signal`). `SaolaTransport` có thêm `fetch` (mặc định đi qua `execute`).
- `URLSearchParams` (iOS): mã hoá như trình duyệt (khoảng trắng thành `+`), nhận mảng cặp, có `getAll`, `set` giữ vị trí. `fetch` làm mới token sắp hết hạn trước khi gọi API.
- iOS: runtime JS có `App.Native` (trước đây service TS gọi thiết bị hỏng mà không báo gì).
- `JSBridge.link` (Swift): liên kết có `@click` chạy handler rồi theo liên kết, trừ khi gọi `preventDefault()`.
- `App.Http.upload(url, field, name, fields)` (Swift, Kotlin): gửi tệp trong kho của app dạng multipart. `SaolaTransport` có thêm `upload` (transport tự viết muốn tải tệp thì ghi đè).
- `saolaAdd` (Swift, Kotlin): `a + b` của hai giá trị động nối chuỗi hoặc cộng số như JavaScript. Mã do compiler mới sinh cần bản runtime này: phát hành cùng nhau.

## 0.4.2 - 2026-12-20

- iOS: dự án có CSS riêng thì ẩn thanh điều hướng của hệ thống; vuốt từ mép trái để quay lại.

## 0.4.1
- Tables (`SaolaTable`), sideways scrolling and CSS `position: sticky` (SwiftUI, `saolaSticky`); Android tables and sideways scrolling. Needed by the code `saola-compiler` 0.0.11 generates.
- Router and shell fixes for the native apps.
- The Swift package builds with Xcode older than 26.


## 0.4.0
- **Breaking**: the iOS/Android runtimes are renamed so "kit" means only the server crate `saola-kit`: Swift module `SaolaKit` → `SaolaNative`, Kotlin module `saolakit` → `saolanative`, package `dev.saola.kit` → `dev.saola.saolanative` (`dev.saola.native` is refused by Android: `native` is a Java keyword). Code from `saola-compiler` 0.0.8+ (current source) imports the new names; an app's hand-written `SaolaNativeActivity.kt` and `settings.gradle.kts` need the same rename.
- **Breaking**: the Tauri commands moved to the new crate `saola-tauri`; the `tauri` feature is gone and no feature is on by default. The keychain they use is public here as `saola_native::keychain`.
- Rust apps name the dependency `saola-native` (the `saolakit` alias is no longer used); generated desktop code imports `saola_native`.

## 0.3.1
- `App.Native.*` on every native runtime (iOS, macOS, Android, Linux, Windows): notifications, files, image picker and camera, audio record and play, text to speech, clipboard, share, links, contacts, location, biometrics, motion, vibration, torch, keep-awake and device status. A platform without a feature answers `{ ok: false, error }` instead of failing.
- Width media queries: the runtimes report the window width so views compiled by `saola-compiler` 0.0.8 can choose a layout (`SaolaAdaptive` in SwiftUI, `Ctx::width()` on desktop). WinUI has no resize event yet and always uses the wide layout.
- Desktop: image element; a fixed width no longer centres a child of a row vertically; the GTK window opens at 1080×760.
- Android and SwiftUI apps that use camera, microphone, location, contacts or biometrics must declare the permission in `AndroidManifest.xml` / `Info.plist`.
- Windows is type-checked only.

## 0.3.0
- New feature `desktop`: the runtime of native desktop apps (GTK 4 + libadwaita on Linux, WinUI 3 on Windows), driven by the code `rust-saoc native-build --emit=rust` generates. It replaces the short-lived `saolakit` crate; an app shell depends on this crate renamed to `saolakit`, so generated code is unchanged. The refresh token is kept in the OS keychain, so the login survives a restart. Use `default-features = false` to leave Tauri out. Prototype: WinUI is type-checked only.
- The Tauri commands are unchanged and now sit behind the default feature `tauri`.

## 0.2.0
- SaolaKit, the runtime that `rust-saoc native-build` targets, ships in this repository for both platforms: `swift/` (Swift package, SwiftUI) and `kotlin/saolakit` (Android library, Jetpack Compose). Not part of the crate; the Rust Tauri commands are unchanged.
- Both sides carry the same pieces: `SaolaValue`, root view and router with the generated routes table, `SaolaHttpService` with Bearer auth (Keychain on Apple, Keystore on Android) and guard objects (`user`, `check`, `guest`, `id`), `SaolaLive` server-sent events that reconnect and follow the app lifecycle, `App` services (`Event`, `Store`, `Storage`, `I18n`) and the `Helper` functions translated scripts call (strings, arrays, math, dates, HTML, types).
- `spec/vectors` holds expected results generated from the real web client (`scripts/vectors.sh`); Swift and Kotlin tests run the same vectors so the three runtimes agree.

## 0.1.1
- The key rule (`saola.` prefix, at most 64 characters) is one function with its own test that runs on every platform, and a rejected key now says why.
- README: install with `cargo add saola-native` (it is on crates.io), the Rust 1.99 requirement and the `tauri init` `rust-version` pin, what was verified (macOS, iOS Simulator, Android emulator) and what was not (physical Android, token across an Android restart, Windows, Linux), how to run the tests.

## 0.1.0
- First release: `secure_get`, `secure_set`, `secure_delete` as Tauri commands over the OS keychain and the Android Keystore.
