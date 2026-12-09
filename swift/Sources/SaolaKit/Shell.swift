import SwiftUI

/// Layout hệ thống `_native.shell` (§2.2 ưu tiên 4): khung điều hướng + cuộn + lề + đặt tiêu đề. Dùng khi view web có `@extends`
/// mà không có layout native; nội dung các `@block` của trang đi vào `content`.
public struct NativeShell<Content: View>: View {
    private let title: String
    private let padded: Bool
    private let background: Color?
    private let content: Content
    @Environment(\.saolaInsideRoot) private var insideRoot

    /// `padded: false` khi dự án có CSS riêng (lề, nền, cỡ chữ do CSS quyết định); `background` là nền của `html`/`body`, phủ cả màn hình.
    public init(title: String = "", padded: Bool = true, background: Color? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.padded = padded
        self.background = background
        self.content = content()
    }

    public var body: some View {
        if insideRoot {
            scroll
        } else {
            NavigationStack { scroll }
        }
    }

    private var scroll: some View {
        ScrollView {
            if padded {
                content
                    .padding(24)
                    .frame(maxWidth: 620, alignment: .leading)
                    .frame(maxWidth: .infinity)
            } else {
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background((background ?? Color.clear).ignoresSafeArea())
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(padded ? .automatic : .hidden, for: .navigationBar)
        #endif
        .navigationTitle(title)
    }
}
