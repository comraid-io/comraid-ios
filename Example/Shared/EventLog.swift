import Foundation

/// The App Group shared by the app and the Notification Service Extension.
/// Passed to the SDK as `storageSuiteName` in both places.
let appGroup = "group.io.comraid.example.ios"

/// A tiny event log kept in the App Group, so lines written by the extension show up in the app.
enum EventLog {
  static let changed = Notification.Name("EventLog.changed")
  private static let key = "example.event_log"

  static var lines: [String] {
    UserDefaults(suiteName: appGroup)?.stringArray(forKey: key) ?? []
  }

  /// Best effort: simultaneous writes from the app and the extension can drop a line.
  static func add(_ message: String) {
    let time = Date().formatted(date: .omitted, time: .standard)
    let defaults = UserDefaults(suiteName: appGroup)
    defaults?.set(Array((["\(time)  \(message)"] + lines).prefix(200)), forKey: key)
    NSLog("[ComRaidExample] %@", message)
    NotificationCenter.default.post(name: changed, object: nil)
  }

  static func clear() {
    UserDefaults(suiteName: appGroup)?.removeObject(forKey: key)
    NotificationCenter.default.post(name: changed, object: nil)
  }
}
