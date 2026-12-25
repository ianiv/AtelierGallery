import SwiftUI

@main
struct AtelierGalleryApp: App {
  @UIApplicationDelegateAdaptor private var delegate: AppDelegate
  @State private var model = AppModel.launch()

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(model)
        .onOpenURL { model.handleOpenURL($0) }
    }
  }
}
