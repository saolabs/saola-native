import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// `100vh`/`100dvh` của web: phần nhìn thấy được (màn hình trừ vùng an toàn), đọc lúc chạy.
public enum SaolaViewport {
    @MainActor public static var height: CGFloat {
        #if canImport(UIKit)
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        if let w = windows.first(where: \.isKeyWindow) ?? windows.first {
            return w.bounds.height - w.safeAreaInsets.top - w.safeAreaInsets.bottom
        }
        #endif
        return 844
    }
}
