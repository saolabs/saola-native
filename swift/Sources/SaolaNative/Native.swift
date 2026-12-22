import AVFoundation
import Foundation
import UniformTypeIdentifiers
import UserNotifications
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// `App.Native.*`: tính năng của thiết bị. Lời gọi nào cũng trả `{ ok, error, ... }`, không ném lỗi,
/// để script `.sao` xử lý giống nhau trên mọi nền tảng.
@MainActor
public enum SaolaNative {
    private static var recorder: AVAudioRecorder?
    private static var player: AVAudioPlayer?
    private static let banner = Banner()

    public static func call(_ name: String, _ args: [SaolaValue]) async throws -> SaolaValue {
        let text = { (i: Int) in args.indices.contains(i) ? saolaText(args[i]) : "" }
        do {
            switch name {
            case "sleep":
                try await Task.sleep(for: .milliseconds(Int(args.first.map { saolaNumber($0) } ?? 0)))
                return ok()
            case "info": return info()
            case "notify":
                return try await notify(text(0), text(1), args.indices.contains(2) ? saolaNumber(args[2]) : 0)
            case "startRecording": return try await startRecording()
            case "stopRecording": return stopRecording()
            case "playAudio":
                #if os(iOS)
                try AVAudioSession.sharedInstance().setCategory(.playback)
                try AVAudioSession.sharedInstance().setActive(true)
                #endif
                player = try AVAudioPlayer(contentsOf: try file(text(0)))
                // `from`: giây bắt đầu phát (nhảy tới đoạn hội thoại); quá cuối tệp thì phát từ đầu
                if args.indices.contains(1), saolaNumber(args[1]) > 0, saolaNumber(args[1]) < (player?.duration ?? 0) { player?.currentTime = saolaNumber(args[1]) }
                return player?.play() == true ? ok() : fail("Không phát được tệp.")
            case "pauseAudio":
                player?.pause()
                return ok()
            case "stopAudio":
                player?.stop()
                player = nil
                return ok()
            case "audioStatus":
                return ok([("playing", .bool(player?.isPlaying ?? false)), ("position", .number(((player?.currentTime ?? 0) * 10).rounded() / 10)), ("duration", .number(((player?.duration ?? 0) * 10).rounded() / 10))])
            case "writeFile":
                try text(1).write(to: try file(text(0)), atomically: true, encoding: .utf8)
                return ok()
            case "readFile":
                return ok([("text", .string(try String(contentsOf: try file(text(0)), encoding: .utf8)))])
            case "deleteFile":
                try FileManager.default.removeItem(at: try file(text(0)))
                return ok()
            case "listFiles": return try listFiles()
            case "copy": setClipboard(text(0)); return ok()
            case "paste": return ok([("text", .string(clipboard()))])
            case "vibrate": return vibrate()
            case "share": return share(text(0))
            case "capture": return try await capture()
            case "pickImage": return try await pickImage()
            case "pickFile": return try await pickFile()
            case "pickContact": return await pickContact()
            case "location": return try await location()
            case "authenticate": return try await authenticate(text(0))
            case "status": return await status()
            case "openUrl": return await openUrl(text(0))
            case "torch": return try torch(args.first.map(saolaTruthy) ?? false)
            case "speak": return speak(text(0))
            case "keepAwake": return keepAwake(args.first.map(saolaTruthy) ?? false)
            case "motion": return try await motion()
            default: return fail("`\(name)` chưa có trên nền tảng này.")
            }
        } catch {
            return fail(error.localizedDescription)
        }
    }

    static func ok(_ extra: [(String, SaolaValue)] = []) -> SaolaValue {
        .object(SaolaObject([("ok", .bool(true)), ("error", .string(""))] + extra))
    }

    static func fail(_ message: String) -> SaolaValue {
        .object(SaolaObject([("ok", .bool(false)), ("error", .string(message))]))
    }

    private static func today() -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: Date())
    }

    private static func info() -> SaolaValue {
        #if os(iOS)
        let (platform, version, model) = ("iOS", UIDevice.current.systemVersion, UIDevice.current.model)
        #else
        let (platform, version, model) = ("macOS", ProcessInfo.processInfo.operatingSystemVersionString, "Mac")
        #endif
        return ok([("platform", .string(platform)), ("version", .string(version)), ("model", .string(model)), ("uuid", .string(UUID().uuidString.lowercased())), ("timezone", .string(TimeZone.current.identifier)), ("today", .string(today()))])
    }

    // MARK: thông báo

    /// Hiện thông báo cả khi app đang mở.
    private final class Banner: NSObject, UNUserNotificationCenterDelegate {
        nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
            -> UNNotificationPresentationOptions { [.banner, .sound, .list] }
    }

    private static func notify(_ title: String, _ body: String, _ seconds: Double) async throws -> SaolaValue {
        let center = UNUserNotificationCenter.current()
        center.delegate = banner
        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
            return fail("Chưa được phép gửi thông báo.")
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = seconds > 0 ? UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false) : nil
        try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: trigger))
        return ok()
    }

    // MARK: ghi âm

    private static func startRecording() async throws -> SaolaValue {
        // thiếu khoá này trong Info.plist thì hệ điều hành giết app ngay khi xin quyền
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
            return fail("App thiếu NSMicrophoneUsageDescription trong Info.plist.")
        }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { return fail("Chưa được phép dùng micro.") }
        #if os(iOS)
        try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try AVAudioSession.sharedInstance().setActive(true)
        #endif
        let name = "ghi-am-\(Int(Date().timeIntervalSince1970)).m4a"
        let next = try AVAudioRecorder(url: try file(name), settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
        ])
        guard next.record() else { return fail("Không bắt đầu ghi âm được.") }
        recorder = next
        return ok([("name", .string(name))])
    }

    private static func stopRecording() -> SaolaValue {
        guard let current = recorder else { return fail("Chưa ghi âm.") }
        let seconds = current.currentTime
        current.stop()
        recorder = nil
        return ok([("name", .string(current.url.lastPathComponent)), ("seconds", .number(seconds.rounded()))])
    }

    // MARK: tệp

    private nonisolated static func folder() throws -> URL {
        let base = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = base.appendingPathComponent("saola-files", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Chỉ nhận tên tệp trơn: không cho đi ra ngoài thư mục của app.
    nonisolated static func file(_ name: String) throws -> URL {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        return try folder().appendingPathComponent(name)
    }

    private static func listFiles() throws -> SaolaValue {
        let urls = try FileManager.default.contentsOfDirectory(at: try folder(), includingPropertiesForKeys: [.fileSizeKey])
        let items = urls.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { url -> SaolaValue in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return .object(SaolaObject([
                ("name", .string(url.lastPathComponent)),
                ("size", .number(Double(size))),
                ("audio", .bool(url.pathExtension == "m4a")),
                ("image", .bool(["jpg", "jpeg", "png", "heic", "gif", "webp"].contains(url.pathExtension.lowercased()))),
                ("path", .string(url.path)),
            ]))
        }
        return ok([("files", .array(items))])
    }

    // MARK: bộ nhớ tạm, rung, chia sẻ

    private static func setClipboard(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    private static func clipboard() -> String {
        #if os(iOS)
        UIPasteboard.general.string ?? ""
        #else
        NSPasteboard.general.string(forType: .string) ?? ""
        #endif
    }

    private static func vibrate() -> SaolaValue {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        return ok()
        #else
        return fail("Máy này không rung được.")
        #endif
    }

    private static func share(_ text: String) -> SaolaValue {
        #if os(iOS)
        guard let top = topController() else { return fail("Không mở được bảng chia sẻ.") }
        let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = top.view
        top.present(sheet, animated: true)
        return ok()
        #else
        guard let spot = anchor() else { return fail("Không mở được bảng chia sẻ.") }
        let picker = NSSharingServicePicker(items: [text])
        picker.show(relativeTo: spot.rect, of: spot.view, preferredEdge: .minY)
        return ok()
        #endif
    }
}
