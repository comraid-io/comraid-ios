import Foundation
@preconcurrency import UserNotifications

/// Seam over the notifications currently shown in Notification Center.
protocol DeliveredNotificationCenter: Sendable {
  /// Request identifiers of shown notifications whose `cr_delivery_id` equals `deliveryId`.
  func identifiers(deliveryId: String) async -> [String]
  func remove(identifiers: [String])
}

final class SystemDeliveredNotificationCenter: DeliveredNotificationCenter, @unchecked Sendable {
  private let center: UNUserNotificationCenter

  init(center: UNUserNotificationCenter) {
    self.center = center
  }

  func identifiers(deliveryId: String) async -> [String] {
    // Completion-handler API: `UNNotification` is not Sendable, so only identifiers cross over.
    await withCheckedContinuation { continuation in
      center.getDeliveredNotifications { notifications in
        continuation.resume(returning: notifications.compactMap { notification in
          let request = notification.request
          return Self.matches(request.content.userInfo, deliveryId: deliveryId) ? request.identifier : nil
        })
      }
    }
  }

  func remove(identifiers: [String]) {
    center.removeDeliveredNotifications(withIdentifiers: identifiers)
  }

  static func matches(_ userInfo: [AnyHashable: Any], deliveryId: String) -> Bool {
    (userInfo["cr_delivery_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == deliveryId
  }
}
