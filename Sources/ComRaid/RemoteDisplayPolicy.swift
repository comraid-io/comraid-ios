import Foundation
import UserNotifications

/**
 Decides whether a remote Notification should present in the foreground
 (`userNotificationCenter(_:willPresent:…)`).

 - Data-only Notifications never auto-draw (ADR 0006); apps use `presentNotification`.
 - `displayForegroundNotifications` decides when it is set. When it is not, the Notification shows
   unless the app has a foreground handler, which then decides what to show.
 - What the SDK created itself (`presentNotification`, Local notifications) always shows.
 */
public enum RemoteDisplayPolicy {
  public static func presentationOptions(
    data: [String: String],
    displayForegroundNotifications: Bool?,
    hasForegroundHandler: Bool = false
  ) -> UNNotificationPresentationOptions {
    if PushPayload.isSdkCreated(data) { return shown }
    if PushPayload.isDataOnly(data) { return [] }
    if PushPayload.display(data).title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return []
    }
    return displayForegroundNotifications ?? !hasForegroundHandler ? shown : []
  }

  private static let shown: UNNotificationPresentationOptions = [.banner, .list, .sound]
}
