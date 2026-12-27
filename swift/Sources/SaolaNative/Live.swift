import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Bộ phân tích server-sent events: đưa từng dòng (đã bỏ `\n`), dòng trống kết thúc một sự kiện.
/// Chỉ sự kiện `update` (mặc định của Laravel/Saola) hoặc không tên được trả về; dấu hết luồng `</stream>` bị bỏ.
public struct SaolaSse {
    private var event = ""
    private var data: [String] = []
    public init() {}

    public mutating func feed(_ raw: String) -> String? {
        let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
        if line.isEmpty {
            defer { event = ""; data = [] }
            guard !data.isEmpty, event.isEmpty || event == "update" else { return nil }
            let joined = data.joined(separator: "\n")
            return joined == "</stream>" ? nil : joined
        }
        if line.hasPrefix(":") { return nil }
        let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let field = String(parts[0])
        var value = parts.count > 1 ? String(parts[1]) : ""
        if value.hasPrefix(" ") { value.removeFirst() }
        switch field {
        case "event": event = value
        case "data": data.append(value)
        default: break
        }
        return nil
    }
}

extension SaolaHttp {
    /// Mở một luồng SSE và gọi `onValue` cho từng sự kiện (JSON). Trả khi luồng kết thúc; ném khi lỗi mạng hoặc HTTP khác 2xx.
    /// URL thuộc `apiURL` được gắn Bearer như `request`; 401 thì xin cặp token mới (lần mở lại sẽ dùng nó).
    static func stream(_ url: String, _ onValue: (SaolaValue) async -> Void) async throws {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        var req = URLRequest(url: u, timeoutInterval: 300)
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if isAPI(url), let tokens = SaolaAuth.store.load() {
            req.setValue("Bearer \(tokens.access)", forHTTPHeaderField: "Authorization")
        }
        let (bytes, response) = try await session.bytes(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if status == 401, isAPI(url), SaolaAuth.store.load()?.refresh != nil { _ = await SaolaAuth.refresh() }
            throw Failure(status: status)
        }
        var parser = SaolaSse()
        var line = [UInt8]()
        for try await byte in bytes {
            guard byte == 10 else { line.append(byte); continue }
            let text = String(decoding: line, as: UTF8.self)
            line.removeAll(keepingCapacity: true)
            if let json = parser.feed(text), let value = try? SaolaValue(json: Data(json.utf8)) { await onValue(value) }
        }
    }
}

/// Các luồng thời gian thực của một màn hình (`App.API.getHttpService().listen(url, hàm)` trong script).
/// Màn hình `start()` khi hiện và `stop()` khi ẩn; app xuống nền thì luồng tạm dừng, về nền trước thì mở lại (server gửi ngay trạng thái hiện tại,
/// nên không lỡ thay đổi trong lúc ngủ). Mất kết nối thì tự mở lại, chờ 1s tăng dần tới 15s.
public final class SaolaLive: @unchecked Sendable {
    private struct Sub {
        let id = UUID()
        let url: String
        let handler: (SaolaValue) -> Void
    }

    private final class Backoff: @unchecked Sendable { var seconds = 1.0 }

    private let lock = NSLock()
    private var subs: [Sub] = []
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var started = false
    private var foreground = true
    private var observers: [NSObjectProtocol] = []

    public init() {}

    deinit {
        tasks.values.forEach { $0.cancel() }
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// Đăng ký một luồng; chạy ngay nếu màn hình đang hiện. `handler` chạy trên main actor.
    public func listen(_ url: String, _ handler: @escaping (SaolaValue) -> Void) {
        lock.lock()
        subs.append(Sub(url: url, handler: handler))
        lock.unlock()
        sync()
    }

    public func start() {
        lock.lock()
        started = true
        lock.unlock()
        observe()
        sync()
    }

    public func stop() {
        lock.lock()
        started = false
        lock.unlock()
        sync()
    }

    private func setForeground(_ on: Bool) {
        lock.lock()
        foreground = on
        lock.unlock()
        sync()
    }

    private func sync() {
        lock.lock()
        defer { lock.unlock() }
        if started && foreground {
            for sub in subs where tasks[sub.id] == nil {
                tasks[sub.id] = Task { [weak self] in await self?.run(sub) }
            }
        } else {
            tasks.values.forEach { $0.cancel() }
            tasks.removeAll()
        }
    }

    private func run(_ sub: Sub) async {
        let backoff = Backoff()
        while !Task.isCancelled {
            do {
                try await SaolaHttp.stream(sub.url) { value in
                    backoff.seconds = 1
                    await MainActor.run { sub.handler(value) }
                }
            } catch {}
            if Task.isCancelled { return }
            try? await Task.sleep(nanoseconds: UInt64(backoff.seconds * 1_000_000_000))
            backoff.seconds = min(backoff.seconds * 2, 15)
        }
    }

    private func observe() {
        #if canImport(UIKit) && !os(watchOS)
        lock.lock()
        defer { lock.unlock() }
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in self?.setForeground(false) },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in self?.setForeground(true) },
        ]
        #endif
    }
}

extension SaolaHttp {
    /// Tải một tệp (nhạc, ảnh…) về kho tệp của app dưới tên `name`; URL thuộc `apiURL` được gắn Bearer như `request`.
    static func download(_ url: String, _ name: String) async throws -> SaolaValue {
        let temp = try await fetchFile(url).file
        let target = try SaolaNative.file(name)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temp, to: target)
        return .object(["name": .string(name)])
    }

    /// GET một tệp vào chỗ tạm. Token hết hạn thì làm mới rồi thử lại một lần, như `request`.
    static func fetchFile(_ url: String) async throws -> (file: URL, response: URLResponse) {
        do {
            return try await getFile(url)
        } catch let failure as Failure where failure.status == 401 && isAPI(url) && SaolaAuth.store.load()?.refresh != nil {
            guard await SaolaAuth.refresh() else { throw failure }
            return try await getFile(url)
        }
    }

    private static func getFile(_ url: String) async throws -> (file: URL, response: URLResponse) {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        var req = URLRequest(url: u, timeoutInterval: 120)
        if isAPI(url), let tokens = SaolaAuth.store.load() {
            req.setValue("Bearer \(tokens.access)", forHTTPHeaderField: "Authorization")
        }
        let (temp, response) = try await session.download(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            defer { try? FileManager.default.removeItem(at: temp) }
            throw Failure(status: status, body: (try? SaolaValue(json: Data(contentsOf: temp))) ?? .null)
        }
        return (temp, response)
    }
}
