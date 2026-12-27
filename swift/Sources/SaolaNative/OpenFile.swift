// Theo liên kết tới một tệp của máy chủ như trình duyệt: tải về kèm phiên đăng nhập rồi mở.
import Foundation
#if os(iOS)
import QuickLook
import UIKit
#else
import AppKit
#endif

extension SaolaNative {
    private static var opening = false

    /// Tải `url` rồi mở: iOS xem ngay trong app (nút chia sẻ của màn xem lưu được vào Tệp); macOS hỏi chỗ lưu khi máy chủ trả
    /// `attachment`, còn lại mở bằng app mặc định. Lỗi thì báo bằng hộp thoại.
    static func openFile(_ url: String) async {
        guard !opening else { return } // bấm lại khi đang tải
        opening = true
        defer { opening = false }
        do {
            guard let (temp, response) = try await fetchWithNotice(url) else { return }
            let attachment = isAttachment(response)
            if response.mimeType == "text/html", !attachment { // một trang web, không phải tệp
                try? FileManager.default.removeItem(at: temp)
                _ = await openUrl(url)
                return
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("saola-open/\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(fileName(response))
            try FileManager.default.moveItem(at: temp, to: file)
            try show(file, attachment: attachment)
        } catch {
            alert((error as? SaolaHttp.Failure)?.message ?? error.localizedDescription)
        }
    }

    nonisolated static func isAttachment(_ response: URLResponse) -> Bool {
        let head = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        return head.lowercased().hasPrefix("attachment")
    }

    /// Tên máy chủ đặt (`Content-Disposition`), không có thì đoạn cuối của địa chỉ; không cho đi ra ngoài thư mục.
    nonisolated static func fileName(_ response: URLResponse) -> String {
        let name = (response.suggestedFilename ?? "").components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "_")
        return ["", ".", ".."].contains(name) ? "file" : name
    }

    private static func say(_ vi: String, _ en: String) -> String { SaolaApp.i18n.locale.hasPrefix("vi") ? vi : en }

    #if os(iOS)
    /// `nil` khi người dùng bấm Hủy. Tải quá 0,6 giây mới hiện hộp chờ.
    private static func fetchWithNotice(_ url: String) async throws -> (URL, URLResponse)? {
        let fetch = Task { try await SaolaHttp.fetchFile(url) }
        let notice = Task { () -> UIAlertController? in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let top = topController() else { return nil }
            let box = UIAlertController(title: say("Đang tải tệp…", "Downloading…"), message: nil, preferredStyle: .alert)
            box.addAction(UIAlertAction(title: say("Hủy", "Cancel"), style: .cancel) { _ in fetch.cancel() })
            top.present(box, animated: false) // đang chạy hiệu ứng thì không đóng ngay được
            return box
        }
        let result = await fetch.result
        notice.cancel()
        let box = await notice.value
        if fetch.isCancelled { return nil }
        if let box, box.presentingViewController != nil { // đợi đóng hẳn rồi mới mở được màn khác
            await withCheckedContinuation { done in box.dismiss(animated: false) { done.resume() } }
        }
        let got = try result.get()
        return (got.file, got.response)
    }

    private static func show(_ file: URL, attachment: Bool) throws {
        let source = FilePreview(file)
        let preview = QLPreviewController()
        preview.dataSource = source
        // tự bọc thanh điều hướng: mở thẳng `QLPreviewController` thì ảnh hiện trên nền đen, không thấy nút đóng
        let screen = UINavigationController(rootViewController: preview)
        preview.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak screen] _ in
            screen?.dismiss(animated: true) {
                try? FileManager.default.removeItem(at: source.file.deletingLastPathComponent()) // cũng giữ `source`: `dataSource` là tham chiếu yếu
            }
        })
        // `.fullScreen` gỡ màn bên dưới: view chạy lại unmounted/mounted và mất trạng thái
        screen.modalPresentationStyle = .overFullScreen
        topController()?.present(screen, animated: true)
    }

    private static func alert(_ message: String) {
        let box = UIAlertController(title: say("Không tải được tệp", "Could not download the file"), message: message, preferredStyle: .alert)
        box.addAction(UIAlertAction(title: "OK", style: .default))
        topController()?.present(box, animated: true)
    }

    private final class FilePreview: NSObject, QLPreviewControllerDataSource {
        let file: URL
        init(_ file: URL) { self.file = file }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { file as NSURL }
    }
    #else
    private static func fetchWithNotice(_ url: String) async throws -> (URL, URLResponse)? {
        let got = try await SaolaHttp.fetchFile(url)
        return (got.file, got.response)
    }

    private static func show(_ file: URL, attachment: Bool) throws {
        guard attachment else {
            NSWorkspace.shared.open(file)
            return
        }
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.lastPathComponent
        guard panel.runModal() == .OK, let target = panel.url else { return }
        try? FileManager.default.removeItem(at: target) // bảng lưu đã hỏi ghi đè
        try FileManager.default.moveItem(at: file, to: target)
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }

    private static func alert(_ message: String) {
        let box = NSAlert()
        box.messageText = say("Không tải được tệp", "Could not download the file")
        box.informativeText = message
        box.runModal()
    }
    #endif
}
