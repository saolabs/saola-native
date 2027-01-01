import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Một mục trên thanh tab hệ thống (do `SUINavBar` gửi lên cho `SaolaRoot` hiển thị bằng `UITabBarController` gốc trên iOS 26+).
public struct SaolaNativeTabItem {
    public let id: String
    public let title: String
    public let badge: String
    #if os(iOS)
    public let image: UIImage?
    #endif
    public let active: Bool
    public let select: @MainActor () -> Void

    #if os(iOS)
    public init(id: String, title: String, badge: String = "", image: UIImage? = nil, active: Bool = false, select: @escaping @MainActor () -> Void) {
        self.id = id
        self.title = title
        self.badge = badge
        self.image = image
        self.active = active
        self.select = select
    }
    #else
    public init(id: String, title: String, badge: String = "", active: Bool = false, select: @escaping @MainActor () -> Void) {
        self.id = id
        self.title = title
        self.badge = badge
        self.active = active
        self.select = select
    }
    #endif
}

/// Trạng thái dùng chung của thanh tab hệ thống: giữ một `UITabBarController` xuyên suốt các lần đổi màn (`SaolaRouter.replace`)
/// để hiệu ứng giọt nước kính lỏng (Liquid Glass) của iOS 26+ trượt mượt không bị gián đoạn.
@MainActor
public final class SaolaTabBarState: ObservableObject {
    public static let shared = SaolaTabBarState()

    @Published public private(set) var items: [SaolaNativeTabItem] = []
    @Published public private(set) var tint: Color = .accentColor
    @Published public private(set) var visible: Bool = false

    private var owner: UUID?
    private var clearTask: Task<Void, Never>?

    public func update(owner id: UUID, items: [SaolaNativeTabItem], tint: Color) {
        clearTask?.cancel()
        clearTask = nil
        owner = id
        self.items = items
        self.tint = tint
        self.visible = !items.isEmpty
    }

    public func clear(owner id: UUID) {
        guard owner == id else { return }
        clearTask?.cancel()
        // Chờ 1 nhịp ngắn để màn mới (sau `SaolaRouter.replace`) kịp nhận quyền sở hữu mà không làm nháy ẩn thanh tab.
        clearTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard !Task.isCancelled, self.owner == id else { return }
            self.visible = false
        }
    }
}

private struct SaolaHasNativeTabHostKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// `true` trên iOS 26+ khi `SaolaRoot` đã bọc bằng `UITabBarController` gốc của hệ thống.
    public var saolaHasNativeTabHost: Bool {
        get { self[SaolaHasNativeTabHostKey.self] }
        set { self[SaolaHasNativeTabHostKey.self] = newValue }
    }
}

#if os(iOS)
@available(iOS 26.0, *)
struct SaolaNativeTabHost<Content: View>: UIViewControllerRepresentable {
    @ObservedObject private var state = SaolaTabBarState.shared
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    func makeUIViewController(context: Context) -> SaolaTabController<Content> {
        let controller = SaolaTabController(rootView: content)
        controller.apply(items: state.items, tint: state.tint, visible: state.visible)
        return controller
    }

    func updateUIViewController(_ uiViewController: SaolaTabController<Content>, context: Context) {
        uiViewController.updateRootView(content)
        uiViewController.apply(items: state.items, tint: state.tint, visible: state.visible)
    }
}

@available(iOS 26.0, *)
final class SaolaTabController<Content: View>: UITabBarController, UITabBarControllerDelegate {
    private let contentHost: UIHostingController<Content>
    private var currentIds: [String] = []
    private var currentItems: [SaolaNativeTabItem] = []
    private var placeholders: [UIViewController] = []
    private var waiting: DispatchWorkItem?

    init(rootView: Content) {
        self.contentHost = UIHostingController(rootView: rootView)
        super.init(nibName: nil, bundle: nil)
        self.delegate = self
        self.mode = .tabBar
        self.contentHost.view.backgroundColor = .clear
        let initial = makePlaceholder()
        self.placeholders = [initial]
        self.setViewControllers([initial], animated: false)
        attachContent(to: initial)
        self.setTabBarHidden(true, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func updateRootView(_ rootView: Content) {
        contentHost.rootView = rootView
    }

    private func makePlaceholder() -> UIViewController {
        let vc = UIViewController()
        vc.view.backgroundColor = .clear
        return vc
    }

    private func attachContent(to target: UIViewController) {
        if contentHost.parent === target {
            contentHost.view.frame = target.view.bounds
            return
        }
        contentHost.willMove(toParent: nil)
        contentHost.view.removeFromSuperview()
        contentHost.removeFromParent()

        target.addChild(contentHost)
        contentHost.view.frame = target.view.bounds
        contentHost.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        target.view.addSubview(contentHost.view)
        contentHost.didMove(toParent: target)
    }

    func apply(items: [SaolaNativeTabItem], tint: Color, visible: Bool) {
        // Dời nội dung sang tab khác khi một bảng (đăng nhập, chọn tệp, hộp thoại) đang mở hay đang đóng thì màn vừa
        // đẩy vào NavigationStack ra trống: chờ bảng đóng xong. Lần gọi sau thay lần đang chờ.
        waiting?.cancel()
        waiting = nil
        if presentedViewController != nil {
            let retry = DispatchWorkItem { [weak self] in self?.apply(items: items, tint: tint, visible: visible) }
            waiting = retry
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: retry)
            return
        }
        currentItems = items
        tabBar.tintColor = UIColor(tint)

        if !items.isEmpty {
            let ids = items.map(\.id)
            if ids != currentIds {
                currentIds = ids
                let vcs = items.enumerated().map { idx, item -> UIViewController in
                    let vc = makePlaceholder()
                    let barItem = UITabBarItem(title: item.title, image: item.image, tag: idx)
                    barItem.badgeValue = item.badge.isEmpty ? nil : item.badge
                    vc.tabBarItem = barItem
                    return vc
                }
                placeholders = vcs
                setViewControllers(vcs, animated: false)
            } else {
                for (idx, item) in items.enumerated() where idx < placeholders.count {
                    let barItem = placeholders[idx].tabBarItem
                    if barItem?.title != item.title { barItem?.title = item.title }
                    if let img = item.image, barItem?.image !== img { barItem?.image = img }
                    let badge = item.badge.isEmpty ? nil : item.badge
                    if barItem?.badgeValue != badge { barItem?.badgeValue = badge }
                }
            }

            if let activeIdx = items.firstIndex(where: \.active), activeIdx < placeholders.count {
                if selectedIndex != activeIdx {
                    selectedIndex = activeIdx
                }
                attachContent(to: placeholders[activeIdx])
            } else if let current = selectedViewController {
                attachContent(to: current)
            }
        }

        let shouldHide = !visible || items.isEmpty
        if isTabBarHidden != shouldHide {
            setTabBarHidden(shouldHide, animated: !shouldHide)
        }
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        guard let idx = placeholders.firstIndex(where: { $0 === viewController }),
              idx < currentItems.count else {
            return true
        }
        // Gắn nội dung sang tab đích trước khi UIKit chạy chuyển cảnh giọt nước kính lỏng
        attachContent(to: viewController)
        currentItems[idx].select()
        return true
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        attachContent(to: viewController)
    }
}
#endif
