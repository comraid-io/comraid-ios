import SwiftUI

@main
struct ExampleApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

  var body: some Scene {
    WindowGroup {
      ContentView(model: .shared)
        .onOpenURL { AppModel.shared.open(deepLink: $0.absoluteString) }
    }
  }
}
