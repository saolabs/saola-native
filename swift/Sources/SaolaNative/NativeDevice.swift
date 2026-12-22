// Phần của `App.Native` cần màn hình hệ thống hoặc cảm biến: ảnh, chọn tệp, danh bạ, vị trí, sinh trắc học…
import AVFoundation
import Contacts
import ContactsUI
import CoreLocation
import LocalAuthentication
import Network
import SwiftUI
#if os(iOS)
import CoreMotion
import PhotosUI
import UIKit
#else
import AppKit
#endif

/// Ảnh trên máy, cho `<img src="{{ đường_dẫn }}">`.
public struct SaolaImage: View {
    private let path: String

    public init(_ path: String) { self.path = path }

    /// Đường dẫn tệp trên máy, hoặc địa chỉ ảnh của máy chủ (`https://…` / `/assets/…` so với `SaolaRoutes.apiURL`).
    private var remote: URL? {
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return URL(string: path) }
        guard path.hasPrefix("/"), !FileManager.default.fileExists(atPath: path), !SaolaRoutes.apiURL.isEmpty else { return nil }
        return URL(string: SaolaRoutes.apiURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path)
    }

    public var body: some View {
        #if os(iOS)
        if let image = UIImage(contentsOfFile: path) { Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity) }
        else if let url = remote { remoteImage(url) }
        #else
        if let image = NSImage(contentsOfFile: path) { Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity) }
        else if let url = remote { remoteImage(url) }
        #endif
    }

    private func remoteImage(_ url: URL) -> some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image { image.resizable().scaledToFit() } else { Color.clear }
        }
    }
}

extension SaolaNative {
    /// Thiếu khoá mô tả trong Info.plist thì hệ điều hành giết app ngay khi xin quyền.
    static func declared(_ key: String) -> Bool { Bundle.main.object(forInfoDictionaryKey: key) != nil }

    static func stamp(_ prefix: String, _ ext: String) -> String { "\(prefix)-\(Int(Date().timeIntervalSince1970)).\(ext)" }

    private static func stored(_ name: String, _ url: URL, _ extra: [(String, SaolaValue)] = []) -> SaolaValue {
        ok([("name", .string(name)), ("path", .string(url.path))] + extra)
    }

    /// Chép tệp người dùng chọn vào thư mục của app.
    private static func take(_ source: URL) throws -> SaolaValue {
        let name = source.lastPathComponent
        let target = try file(name)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: source, to: target)
        return stored(name, target)
    }

    static func authenticate(_ reason: String) async throws -> SaolaValue {
        #if os(iOS)
        guard declared("NSFaceIDUsageDescription") else { return fail("App thiếu NSFaceIDUsageDescription trong Info.plist.") }
        #endif
        let context = LAContext()
        var problem: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else {
            return fail(problem?.localizedDescription ?? "Máy chưa đặt khoá màn hình.")
        }
        return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) ? ok() : fail("Không xác thực được.")
    }

    static func status() async -> SaolaValue {
        let monitor = NWPathMonitor()
        let network: String = await withCheckedContinuation { done in
            monitor.pathUpdateHandler = { path in
                monitor.pathUpdateHandler = nil
                monitor.cancel()
                let kind = path.status != .satisfied ? "none"
                    : path.usesInterfaceType(.wifi) ? "wifi"
                    : path.usesInterfaceType(.cellular) ? "cellular"
                    : "ethernet"
                done.resume(returning: kind)
            }
            monitor.start(queue: .global())
        }
        var battery = -1.0
        var charging = false
        #if os(iOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        if level >= 0 { battery = Double((level * 100).rounded()) }
        charging = [.charging, .full].contains(UIDevice.current.batteryState)
        #endif
        return ok([("network", .string(network)), ("battery", .number(battery)), ("charging", .bool(charging))])
    }

    static func openUrl(_ text: String) async -> SaolaValue {
        // chỉ các scheme vô hại: chuỗi từ script không được mở tệp hay app tuỳ ý
        // đường dẫn `/x` mở trên site của app (như SaolaRouter)
        let base = SaolaRoutes.apiURL.hasSuffix("/") ? String(SaolaRoutes.apiURL.dropLast()) : SaolaRoutes.apiURL
        let full = text.hasPrefix("/") && !text.hasPrefix("//") ? base + text : text
        guard let url = URL(string: full), ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") else {
            return fail("Chỉ mở được liên kết http, https, mailto, tel.")
        }
        #if os(iOS)
        return await UIApplication.shared.open(url) ? ok() : fail("Máy này không mở được liên kết đó.")
        #else
        return NSWorkspace.shared.open(url) ? ok() : fail("Máy này không mở được liên kết đó.")
        #endif
    }

    private static func chosen(_ contact: CNContact?) -> SaolaValue {
        guard let contact else { return fail("Đã hủy.") }
        let phone = contact.isKeyAvailable(CNContactPhoneNumbersKey) ? contact.phoneNumbers.first?.value.stringValue : nil
        return ok([
            ("name", .string(CNContactFormatter.string(from: contact, style: .fullName) ?? "")),
            ("phone", .string(phone ?? "")),
        ])
    }

    private static let locator = Locator()

    static func location() async throws -> SaolaValue {
        guard declared("NSLocationWhenInUseUsageDescription") else { return fail("App thiếu NSLocationWhenInUseUsageDescription trong Info.plist.") }
        let spot = try await locator.find()
        return ok([
            ("latitude", .number(spot.coordinate.latitude)),
            ("longitude", .number(spot.coordinate.longitude)),
            ("accuracy", .number(spot.horizontalAccuracy.rounded())),
        ])
    }

    static func torch(_ on: Bool) throws -> SaolaValue {
        guard let camera = AVCaptureDevice.default(for: .video), camera.hasTorch else { return fail("Máy này không có đèn pin.") }
        try camera.lockForConfiguration()
        camera.torchMode = on ? .on : .off
        camera.unlockForConfiguration()
        return ok()
    }

    private static let voice = AVSpeechSynthesizer()

    static func speak(_ text: String) -> SaolaValue {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "vi-VN")
        voice.speak(utterance)
        return ok()
    }

    #if os(iOS)
    static func keepAwake(_ on: Bool) -> SaolaValue {
        UIApplication.shared.isIdleTimerDisabled = on
        return ok()
    }

    static func topController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow }
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    /// Mở một màn hệ thống và đợi nó trả kết quả; `nil` là người dùng đóng màn đó.
    private static func present<T>(_ make: (Picker<T>) -> UIViewController) async -> T? {
        guard let top = topController() else { return nil }
        let picker = Picker<T>()
        defer { withExtendedLifetime(picker) {} }
        return await withCheckedContinuation { done in
            picker.done = { done.resume(returning: $0) }
            let screen = make(picker)
            top.present(screen, animated: true)
        }
    }

    static func capture() async throws -> SaolaValue {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return fail("Máy này không có camera.") }
        guard declared("NSCameraUsageDescription") else { return fail("App thiếu NSCameraUsageDescription trong Info.plist.") }
        guard await AVCaptureDevice.requestAccess(for: .video) else { return fail("Chưa được phép dùng camera.") }
        let image: UIImage? = await present { picker in
            let camera = UIImagePickerController()
            camera.sourceType = .camera
            camera.delegate = picker
            return camera
        }
        return try keep(image)
    }

    static func pickImage() async throws -> SaolaValue {
        let chosen: NSItemProvider? = await present { picker in
            var config = PHPickerConfiguration()
            config.filter = .images
            let library = PHPickerViewController(configuration: config)
            library.delegate = picker
            library.presentationController?.delegate = picker
            return library
        }
        guard let chosen else { return fail("Đã hủy.") }
        let image: UIImage? = await withCheckedContinuation { done in
            _ = chosen.loadObject(ofClass: UIImage.self) { value, _ in done.resume(returning: value as? UIImage) }
        }
        return try keep(image)
    }

    private static func keep(_ image: UIImage?) throws -> SaolaValue {
        guard let data = image?.jpegData(compressionQuality: 0.85) else { return fail("Đã hủy.") }
        let name = stamp("anh", "jpg")
        let target = try file(name)
        try data.write(to: target)
        return stored(name, target)
    }

    static func pickFile() async throws -> SaolaValue {
        let url: URL? = await present { picker in
            let documents = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
            documents.delegate = picker
            return documents
        }
        guard let url else { return fail("Đã hủy.") }
        return try take(url)
    }

    static func pickContact() async -> SaolaValue {
        // bảng chọn của hệ thống: app chỉ thấy người được chọn, không cần quyền danh bạ
        let contact: CNContact? = await present { picker in
            let contacts = CNContactPickerViewController()
            contacts.delegate = picker
            return contacts
        }
        return chosen(contact)
    }

    private static let sensors = CMMotionManager()

    static func motion() async throws -> SaolaValue {
        guard sensors.isAccelerometerAvailable else { return fail("Máy này không có cảm biến gia tốc.") }
        sensors.startAccelerometerUpdates()
        defer { sensors.stopAccelerometerUpdates() }
        try await Task.sleep(nanoseconds: 300_000_000)
        guard let a = sensors.accelerometerData?.acceleration else { return fail("Cảm biến chưa trả số liệu.") }
        // đổi từ g sang m/s², cùng dấu với Android (máy nằm ngửa thì z dương)
        let value = { (g: Double) in SaolaValue.number((g * -9.81 * 100).rounded() / 100) }
        return ok([("x", value(a.x)), ("y", value(a.y)), ("z", value(a.z))])
    }
    #else
    private static var activity: NSObjectProtocol?

    static func keepAwake(_ on: Bool) -> SaolaValue {
        activity.map(ProcessInfo.processInfo.endActivity)
        activity = on ? ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Ứng dụng giữ màn hình sáng") : nil
        return ok()
    }

    static func motion() async throws -> SaolaValue { fail("Máy này không có cảm biến gia tốc.") }

    static func capture() async throws -> SaolaValue {
        guard declared("NSCameraUsageDescription") else { return fail("App thiếu NSCameraUsageDescription trong Info.plist.") }
        guard let device = AVCaptureDevice.default(for: .video) else { return fail("Máy này không có camera.") }
        guard await AVCaptureDevice.requestAccess(for: .video) else { return fail("Chưa được phép dùng camera.") }
        guard let data = try await Camera().shoot(device) else { return fail("Đã hủy.") }
        let name = stamp("anh", "jpg")
        let target = try file(name)
        try data.write(to: target)
        return stored(name, target)
    }

    /// Điểm neo cho các bảng nổi (danh bạ, chia sẻ): giữa cửa sổ đang dùng.
    static func anchor() -> (view: NSView, rect: NSRect)? {
        guard let view = (NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible })?.contentView else { return nil }
        return (view, NSRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1))
    }

    static func pickContact() async -> SaolaValue {
        guard declared("NSContactsUsageDescription") else { return fail("App thiếu NSContactsUsageDescription trong Info.plist.") }
        guard let spot = anchor() else { return fail("Không mở được danh bạ.") }
        let delegate = ContactChooser()
        let picker = CNContactPicker()
        picker.delegate = delegate
        let contact: CNContact? = await withCheckedContinuation { done in
            delegate.done = { done.resume(returning: $0) }
            picker.showRelative(to: spot.rect, of: spot.view, preferredEdge: .minY)
        }
        return chosen(contact)
    }

    static func pickImage() async throws -> SaolaValue { try choose([.image]) }
    static func pickFile() async throws -> SaolaValue { try choose([.item]) }

    private static func choose(_ types: [UTType]) throws -> SaolaValue {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK, let url = panel.url else { return fail("Đã hủy.") }
        return try take(url)
    }
    #endif
}

#if os(iOS)
/// Một đối tượng nhận kết quả cho mọi bảng chọn của hệ thống.
private final class Picker<T>: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate,
    UIDocumentPickerDelegate, CNContactPickerDelegate, UIAdaptivePresentationControllerDelegate {
    var done: ((T?) -> Void)?

    private func finish(_ value: Any?) {
        done?(value as? T)
        done = nil
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        finish(info[.originalImage])
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
        finish(nil)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        finish(results.first?.itemProvider)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finish(urls.first) }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }
    func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) { finish(contact) }
    func contactPickerDidCancel(_ picker: CNContactPickerViewController) { finish(nil) }
    // vuốt xuống để đóng
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finish(nil) }
}
#else
/// Khung ngắm trong một hộp thoại hệ thống: ảnh xem trước, nút Chụp và Hủy.
@MainActor
private final class Camera: NSObject, AVCapturePhotoCaptureDelegate {
    private let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private var done: CheckedContinuation<Data?, Error>?

    func shoot(_ device: AVCaptureDevice) async throws -> Data? {
        session.addInput(try AVCaptureDeviceInput(device: device))
        session.addOutput(output)
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspect
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.layer = preview
        view.wantsLayer = true
        let alert = NSAlert()
        alert.messageText = "Chụp ảnh"
        alert.accessoryView = view
        alert.addButton(withTitle: "Chụp")
        alert.addButton(withTitle: "Hủy")
        session.startRunning()
        defer { session.stopRunning() }
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return try await withCheckedThrowingContinuation { next in
            done = next
            output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        Task { @MainActor in
            if let error { done?.resume(throwing: error) } else { done?.resume(returning: data) }
            done = nil
        }
    }
}

private final class ContactChooser: NSObject, CNContactPickerDelegate {
    var done: ((CNContact?) -> Void)?

    private func finish(_ contact: CNContact?) {
        done?(contact)
        done = nil
    }

    func contactPicker(_ picker: CNContactPicker, didSelect contact: CNContact) { finish(contact) }
    // đóng bảng mà chưa chọn ai
    func contactPickerDidClose(_ picker: CNContactPicker) { finish(nil) }
}
#endif

private final class Locator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation, Error>] = []

    @MainActor
    func find() async throws -> CLLocation {
        try await withCheckedThrowingContinuation { next in
            waiting.append(next)
            manager.delegate = self
            locationManagerDidChangeAuthorization(manager)
        }
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        let all = waiting
        waiting = []
        all.forEach { $0.resume(with: result) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard !waiting.isEmpty else { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            finish(.failure(NSError(domain: "saola", code: 1, userInfo: [NSLocalizedDescriptionKey: "Chưa được phép dùng vị trí."])))
        default: manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let last = locations.last { finish(.success(last)) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { finish(.failure(error)) }
}
