import SwiftUI

/// Layout hệ thống `_native.shell` (§2.2 ưu tiên 4): khung điều hướng + cuộn + lề + đặt tiêu đề. Dùng khi view web có `@extends`
/// mà không có layout native; nội dung các `@block` của trang đi vào `content`.
public struct NativeShell<Content: View>: View {
    private let title: String
    private let padded: Bool
    private let scrollable: Bool
    private let background: Color?
    private let content: Content
    @Environment(\.saolaInsideRoot) private var insideRoot
    @Environment(\.colorScheme) private var colorScheme

    /// `padded: false` khi dự án có CSS riêng (lề, nền, cỡ chữ do CSS quyết định); `background` là nền của `html`/`body`, phủ cả màn hình.
    public init(
        title: String = "",
        padded: Bool = true,
        scrollable: Bool = true,
        background: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.padded = padded
        self.scrollable = scrollable
        self.background = background
        self.content = content()
    }

    public var body: some View {
        if insideRoot {
            shellBody
        } else {
            NavigationStack { shellBody }
        }
    }

    @ViewBuilder
    private var innerContent: some View {
        if padded {
            content
                .padding(24)
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
        } else {
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var container: some View {
        if scrollable {
            ScrollView {
                innerContent
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            // CSS dự án thì không có thanh điều hướng che: cắt ở vùng an toàn để chữ không trượt đè lên đồng hồ (như Android)
            .modifier(ClipToSafeArea(enabled: !padded))
        } else {
            innerContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private var shellBody: some View {
        let base = container
            .background((background ?? Color.clear).ignoresSafeArea())
            .preferredColorScheme(nil)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(padded ? .automatic : .hidden, for: .navigationBar)
            .toolbarColorScheme(colorScheme, for: .navigationBar)
            #endif
        if title.isEmpty {
            base
        } else {
            base.navigationTitle(title)
        }
    }
}

private struct ClipToSafeArea: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.clipped()
        } else {
            content
        }
    }
}
