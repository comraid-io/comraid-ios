import Foundation
import UserNotifications

/**
 For `Example/SimulatorTests/run`. With the launch argument `-simulatorReport YES` the app starts with
 no Notifications and an empty log, then keeps writing what is in Notification Center and the log to
 `Documents/report.json`, where the script reads it.
 */
enum SimulatorReport {
  struct Report: Codable {
    var visible: [String]
    var log: [String]
  }

  static let isOn = UserDefaults.standard.bool(forKey: "simulatorReport")

  @MainActor
  static func start() {
    guard isOn else { return }
    UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    EventLog.clear()
    Task { @MainActor in
      let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("report.json")
      while true {
        let shown = await UNUserNotificationCenter.current().deliveredNotifications()
        let report = Report(visible: shown.map(\.request.content.title), log: EventLog.lines)
        try? JSONEncoder().encode(report).write(to: file, options: .atomic)
        try? await Task.sleep(nanoseconds: 300_000_000)
      }
    }
  }
}
