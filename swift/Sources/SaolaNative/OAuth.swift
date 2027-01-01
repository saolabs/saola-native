import Foundation
#if canImport(AuthenticationServices) && (os(iOS) || os(macOS))
import AuthenticationServices
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Đăng nhập qua bên thứ ba (Google…) bằng bảng đăng nhập của hệ thống (`ASWebAuthenticationSession`): WebView nhúng bị Google chặn.
///
/// Luồng: mở `start` (route `web`, thêm `query`) trong bảng đăng nhập → máy chủ xong việc thì chuyển về `scheme://…?ticket=…` →
/// app đổi vé lấy phiên của chính nó bằng POST `exchange` (route `api`, một lần dùng) rồi nhận ảnh chụp `auth` như `App.Auth.client.login`.
///
/// Mỗi lượt có một `state` bí mật, gửi lúc mở `start` và lúc đổi vé, không bao giờ nằm trong liên kết trả về: máy chủ chỉ nhận vé kèm đúng
/// `state` của lượt đó, nên vé rơi vào app khác cũng vô dụng.
extension SaolaAuth {
    /// `false` khi người dùng đóng bảng đăng nhập; ném lỗi khi máy chủ từ chối vé.
    @MainActor
    public static func oauth(start: String, exchange: String, scheme: String, query: [String: String] = [:]) async throws -> Bool {
        let path = SaolaRoutes.href(start)
        guard !path.isEmpty, !SaolaRoutes.apiURL.isEmpty else {
            throw Failure(message: "route `\(start)` chưa đăng ký hoặc app chưa có địa chỉ máy chủ")
        }
        let state = newState()
        guard let url = oauthAddress(path, query, state: state) else { throw Failure(message: "địa chỉ đăng nhập không hợp lệ") }

        let callback: URL? = try await withCheckedThrowingContinuation { (done: CheckedContinuation<URL?, Error>) in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { result, error in
                if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin { done.resume(returning: nil) }
                else if let error { done.resume(throwing: error) }
                else { done.resume(returning: result) }
            }
            let anchor = OAuthAnchor()
            session.presentationContextProvider = anchor
            holder = (session, anchor)
            if !session.start() { done.resume(throwing: Failure(message: "không mở được bảng đăng nhập")) }
        }
        holder = nil
        guard let callback else { return false }
        guard let ticket = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "ticket" })?.value, !ticket.isEmpty else {
            throw Failure(message: "đăng nhập không trả về vé")
        }
        try await redeem(ticket, state: state, exchange: exchange)
        return true
    }

    /// 64 ký tự hex từ bộ sinh số ngẫu nhiên an toàn.
    static func newState() -> String {
        (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
    }

    static func oauthAddress(_ path: String, _ query: [String: String], state: String) -> URL? {
        var parts = URLComponents(string: SaolaRoutes.apiURL + path)
        let all = query.merging(["state": state]) { $1 }
        parts?.queryItems = all.keys.sorted().map { URLQueryItem(name: $0, value: all[$0]) }
        return parts?.url
    }

    /// Đổi vé lấy phiên; ném lỗi khi máy chủ từ chối.
    @MainActor
    static func redeem(_ ticket: String, state: String, exchange: String) async throws {
        let reply = try await SaolaHttp.request("POST", try route(exchange), .object(["ticket": .string(ticket), "state": .string(state)]))
        if isValidSnapshot(reply["auth"]) { try? sync(reply["auth"]) }
    }

    // ASWebAuthenticationSession và chỗ neo phải sống tới khi xong
    @MainActor private static var holder: (ASWebAuthenticationSession, OAuthAnchor)?
}

private final class OAuthAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first.map { UIWindow(windowScene: $0) } ?? UIWindow()
        #else
        return NSApplication.shared.keyWindow ?? NSWindow()
        #endif
    }
}
#else
extension SaolaAuth {
    public static func oauth(start: String, exchange: String, scheme: String, query: [String: String] = [:]) async throws -> Bool {
        throw Failure(message: "Nền tảng này chưa đăng nhập được bằng tài khoản bên thứ ba trong app.")
    }
}
#endif
