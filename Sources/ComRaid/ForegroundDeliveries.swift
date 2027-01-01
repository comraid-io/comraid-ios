import Foundation

/**
 What happened to recent Deliveries while the app was open. The host makes two calls per push
 (`handleRemoteNotification`, then `presentationOptions`), and the handler may call
 `presentNotification` before or after the second one. This keeps them to one decision and one
 Notification per Delivery.
 */
struct ForegroundDeliveries {
  private struct Entry {
    var hadHandler: Bool?
    var presented = false
    var shownBySystem = false
  }

  private static let limit = 50
  private var entries: [String: Entry] = [:]
  private var order: [String] = []

  /// A push arrived. The handlers attached now decide, even if one is added or removed meanwhile.
  mutating func arrived(_ deliveryId: String?, hasHandler: Bool) {
    guard let deliveryId else { return }
    entries[deliveryId] = nil
    update(deliveryId) { $0.hadHandler = hasHandler }
  }

  func hadHandler(_ deliveryId: String?) -> Bool? {
    deliveryId.flatMap { entries[$0]?.hadHandler }
  }

  mutating func setPresented(_ deliveryId: String?, _ presented: Bool) {
    guard let deliveryId else { return }
    update(deliveryId) { $0.presented = presented }
  }

  func wasPresented(_ deliveryId: String?) -> Bool {
    deliveryId.flatMap { entries[$0]?.presented } ?? false
  }

  mutating func setShownBySystem(_ deliveryId: String?) {
    guard let deliveryId else { return }
    update(deliveryId) { $0.shownBySystem = true }
  }

  func wasShownBySystem(_ deliveryId: String) -> Bool {
    entries[deliveryId]?.shownBySystem ?? false
  }

  private mutating func update(_ deliveryId: String, _ change: (inout Entry) -> Void) {
    change(&entries[deliveryId, default: Entry()])
    order.removeAll { $0 == deliveryId }
    order.append(deliveryId)
    if order.count > Self.limit { entries[order.removeFirst()] = nil }
  }
}
