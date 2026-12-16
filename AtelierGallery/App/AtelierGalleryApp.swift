import SwiftUI

@main
struct AtelierGalleryApp: App {
  @State private var model = AppModel.launch()

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(model)
        .environment(\.originalUpgrader, Self.originalUpgrader)
        .onOpenURL { model.handleOpenURL($0) }
    }
  }

  private static var originalUpgrader: any OriginalUpgrader {
    #if DEBUG
    LaunchOptions.current.originalUpgrader
    #else
    NoOriginalUpgrade()
    #endif
  }
}
