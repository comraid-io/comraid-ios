import ComRaid
import Foundation

/// What the example does with a push that arrives while the app is open.
enum ForegroundChoice: String, CaseIterable, Identifiable {
  case noHandler, show, popup, local, ignore

  var id: String { rawValue }

  var label: String {
    switch self {
    case .noHandler: return "No handler"
    case .show: return "Show it"
    case .popup: return "Own popup"
    case .local: return "Local notification"
    case .ignore: return "Ignore"
    }
  }
}

/// The value of `displayForegroundNotifications`.
enum ForegroundSetting: String, CaseIterable, Identifiable {
  case notSet, on, off

  var id: String { rawValue }
  var label: String { self == .notSet ? "Not set" : self == .on ? "true" : "false" }
  var value: Bool? { self == .notSet ? nil : self == .on }
}

/// Saved choices. Launch arguments override them, e.g. `-foregroundChoice ignore -foregroundSetting off`.
enum ForegroundPreferences {
  static var choice: ForegroundChoice {
    get { UserDefaults.standard.string(forKey: "foregroundChoice").flatMap(ForegroundChoice.init) ?? .show }
    set { UserDefaults.standard.set(newValue.rawValue, forKey: "foregroundChoice") }
  }

  static var setting: ForegroundSetting {
    get { UserDefaults.standard.string(forKey: "foregroundSetting").flatMap(ForegroundSetting.init) ?? .notSet }
    set { UserDefaults.standard.set(newValue.rawValue, forKey: "foregroundSetting") }
  }
}
