import ComRaid
import UserNotifications

/// Runs for Notifications with `mutable-content`: attaches the image, registers action buttons
/// and sends the delivered ACK.
final class NotificationService: UNNotificationServiceExtension {
  private var contentHandler: ((UNNotificationContent) -> Void)?
  private var original: UNNotificationContent?

  override func didReceive(
    _ request: UNNotificationRequest,
    withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    self.contentHandler = contentHandler
    original = request.content
    EventLog.add("extension: enriching \"\(request.content.title)\"")
    nonisolated(unsafe) let service = self
    nonisolated(unsafe) let request = request
    // `@Sendable` because Xcode 16 refuses these captures in a plain task closure.
    Task { @Sendable in
      let content = await RemoteNotificationDisplay.enrich(request, storageSuiteName: appGroup)
      service.deliver(content)
    }
  }

  override func serviceExtensionTimeWillExpire() {
    if let original { deliver(original) }
  }

  private func deliver(_ content: UNNotificationContent) {
    contentHandler?(content)
    contentHandler = nil
  }
}
