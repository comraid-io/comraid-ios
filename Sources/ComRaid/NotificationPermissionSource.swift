import Foundation
import UserNotifications

/// OS notification permission as ComRaid reports it on register, token sync, and session.
struct NotificationPermissionSnapshot: Equatable, Sendable {
  var authorizationStatus: ComRaidAuthorizationStatus
  var notificationsEnabled: Bool
}

/// Reads and requests OS notification permission. Production uses `UNUserNotificationCenter`;
/// tests inject a fake so unit tests never touch the real center.
protocol NotificationPermissionSource: Sendable {
  func snapshot() async -> NotificationPermissionSnapshot
  func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
}

/// Maps `UNNotificationSettings` the same way `capabilities()` does.
enum NotificationPermissionMapping {
  static func snapshot(
    authorizationStatus: UNAuthorizationStatus,
    alertSetting: UNNotificationSetting
  ) -> NotificationPermissionSnapshot {
    let status: ComRaidAuthorizationStatus = switch authorizationStatus {
    case .notDetermined: .notDetermined
    case .denied: .denied
    case .authorized: .authorized
    case .provisional: .provisional
    case .ephemeral: .ephemeral
    @unknown default: .unknown
    }
    let enabled = alertSetting == .enabled || authorizationStatus == .provisional
    return NotificationPermissionSnapshot(authorizationStatus: status, notificationsEnabled: enabled)
  }
}

/// Live OS permission via `UNUserNotificationCenter`.
final class SystemNotificationPermissionSource: NotificationPermissionSource, @unchecked Sendable {
  private let center: UNUserNotificationCenter

  init(center: UNUserNotificationCenter) {
    self.center = center
  }

  func snapshot() async -> NotificationPermissionSnapshot {
    let (authorizationStatus, alertSetting) = await withCheckedContinuation {
      (continuation: CheckedContinuation<(UNAuthorizationStatus, UNNotificationSetting), Never>) in
      center.getNotificationSettings { settings in
        continuation.resume(returning: (settings.authorizationStatus, settings.alertSetting))
      }
    }
    return NotificationPermissionMapping.snapshot(
      authorizationStatus: authorizationStatus,
      alertSetting: alertSetting
    )
  }

  func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
      center.requestAuthorization(options: options) { granted, error in
        if let error {
          continuation.resume(throwing: error)
        } else {
          continuation.resume(returning: granted)
        }
      }
    }
  }
}
