import SwiftUI

/// Layout hệ thống `_native.shell` (§2.2 ưu tiên 4): khung điều hướng + cuộn + lề + đặt tiêu đề. Dùng khi view web có `@extends`
/// mà không có layout native; nội dung các `@block` của trang đi vào `content`.
public struct NativeShell<Content: View>: View {
    private let title: String
    private let content: Content

    public init(title: String = "", @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                content
                    .padding(24)
                    .frame(maxWidth: 620, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationTitle(title)
        }
    }
}
