import Foundation
@preconcurrency import UserNotifications

/// Seam for arming / cancelling device Local notifications (mirrors Android `NotificationScheduler`).
protocol LocalNotificationScheduling: Sendable {
  func schedule(_ request: ComRaidScheduleRequest) async throws
  /// Post a Local notification immediately (`UNNotificationRequest` with a nil trigger).
  func present(_ notification: ComRaidNotification) async throws
  /// Register a `UNNotificationCategory` for Local notification action buttons.
  func registerActionCategories(_ actions: [ComRaidNotificationAction]) async
  func cancel(id: String)
  /// Remove an already shown Local notification.
  func removeDelivered(id: String)
}

final class SystemLocalNotificationScheduler: LocalNotificationScheduling, @unchecked Sendable {
  private let center: UNUserNotificationCenter
  private let clock: @Sendable () -> Date

  init(center: UNUserNotificationCenter, clock: @escaping @Sendable () -> Date) {
    self.center = center
    self.clock = clock
  }

  func schedule(_ request: ComRaidScheduleRequest) async throws {
    let interval = max(request.triggerDate.timeIntervalSince(clock()), 0.1)
    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
    try await center.add(
      UNNotificationRequest(
        identifier: request.notification.id,
        content: Self.content(for: request.notification),
        trigger: trigger
      )
    )
  }

  func present(_ notification: ComRaidNotification) async throws {
    // Nil trigger is the UNUserNotificationCenter immediate present.
    try await center.add(
      UNNotificationRequest(identifier: notification.id, content: Self.content(for: notification), trigger: nil)
    )
  }

  func registerActionCategories(_ actions: [ComRaidNotificationAction]) async {
    guard !actions.isEmpty else { return }
    await RemoteNotificationDisplay.registerCategories(
      from: LocalNotificationPayload.userInfo(
        ComRaidNotification(id: "category", title: "category", body: "category", actions: actions)
      ),
      center: center
    )
  }

  private static func content(for notification: ComRaidNotification) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.title = notification.title
    content.body = notification.body
    if let subtitle = notification.subtitle { content.subtitle = subtitle }
    if let category = notification.categoryIdentifier { content.categoryIdentifier = category }
    content.userInfo = notification.userInfo
    content.sound = RemoteNotificationDisplay.sound(named: notification.sound)
    return content
  }

  func cancel(id: String) {
    center.removePendingNotificationRequests(withIdentifiers: [id])
  }

  func removeDelivered(id: String) {
    center.removeDeliveredNotifications(withIdentifiers: [id])
  }
}
