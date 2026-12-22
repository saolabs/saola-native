import SwiftUI

/// A route the web has but this app has no screen for: never a dead end, the person can go back or use the web page.
public struct SaolaMissingScreen: View {
    @Environment(\.openURL) private var openURL
    let route: SaolaRoute

    public init(route: SaolaRoute) { self.route = route }

    public var body: some View {
        let vi = SaolaApp.i18n.locale.hasPrefix("vi")
        let base = SaolaRoutes.apiURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        VStack(spacing: 16) {
            Text(vi ? "Tính năng này chưa có trên ứng dụng." : "This feature is not in the app yet.")
                .multilineTextAlignment(.center)
            Button(vi ? "Quay lại" : "Back") {
                // a tab switch may leave nothing to pop: go to the first screen instead
                SaolaRouter.home()
            }
            .buttonStyle(.borderedProminent)
            if let url = URL(string: base + route.path), url.scheme != nil {
                Button(vi ? "Mở trên web" : "Open on the web") { openURL(url) }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
