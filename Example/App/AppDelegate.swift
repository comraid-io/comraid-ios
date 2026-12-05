import ComRaid
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate {
  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    // Set before launch finishes, or the tap that cold-started the app is lost.
    UNUserNotificationCenter.current().delegate = self
    AppModel.shared.start()
    return true
  }

  // MARK: APNs token

  func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    EventLog.add("APNs token received (\(deviceToken.count) bytes)")
    Task {
      await AppModel.shared.ready()
      await ComRaid.shared.setAPNsDeviceToken(deviceToken)
      await AppModel.shared.register()
    }
  }

  func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    EventLog.add("APNs registration failed: \(error.localizedDescription)")
  }

  // MARK: Receive and open

  /// Called for `content-available` pushes, such as a Data-only Notification.
  func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any]
  ) async -> UIBackgroundFetchResult {
    let foreground = application.applicationState == .active
    await AppModel.shared.ready()
    nonisolated(unsafe) let payload = userInfo
    await ComRaid.shared.handleRemoteNotification(userInfo: payload, appInForeground: foreground)

    // Nothing shows a Data-only Notification unless the app does. The example always shows it.
    let data = userInfo.reduce(into: [String: String]()) { result, entry in
      if let key = entry.key as? String, let value = entry.value as? String { result[key] = value }
    }
    if data["cr_data_only"] == "true" {
      do {
        try await ComRaid.shared.presentNotification(data: data)
        EventLog.add("data-only: shown with presentNotification")
      } catch {
        EventLog.add("presentNotification failed: \(error)")
      }
    }
    return .newData
  }
}

// The methods must stay on the main actor: as `nonisolated async` methods they complete off the main
// thread, and UIKit aborts the app after a tap.
extension AppDelegate: @preconcurrency UNUserNotificationCenterDelegate {
  /// A Notification arrived while the app is in the foreground.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    await AppModel.shared.ready()
    nonisolated(unsafe) let userInfo = notification.request.content.userInfo
    // A Data-only Notification promoted with `presentNotification` comes back through here:
    // it was already handled on receive, so only show it.
    if notification.request.identifier.hasPrefix("comraid.present.") {
      return [.banner, .list, .sound]
    }
    // A Local notification (timer or schedule) is not a push: just show it.
    if !(notification.request.trigger is UNPushNotificationTrigger) {
      return [.banner, .list, .sound]
    }
    await ComRaid.shared.handleRemoteNotification(userInfo: userInfo, appInForeground: true)
    return await ComRaid.shared.presentationOptions(for: userInfo)
  }

  /// The user tapped a Notification or one of its action buttons.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse
  ) async {
    await AppModel.shared.ready()
    // Sends the opened ACK and calls the opened listener registered in AppModel.
    nonisolated(unsafe) let tapped = response
    await ComRaid.shared.handleNotificationResponse(tapped)
  }
}
