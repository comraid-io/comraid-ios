import Foundation

/// Persists configure() settings so ACK / remote handlers can run without a
/// foreground `ComRaid` singleton in this process lifetime.
struct SdkPersistedConfig: Equatable, Sendable {
  var appId: String
  var apiBaseURL: URL
  var apnsEnvironment: APNsEnvironment
  var storageSuiteName: String?
  /// Nil when the app did not set it.
  var displayForegroundNotifications: Bool?
}

final class SdkConfigStore: @unchecked Sendable {
  private let defaults: UserDefaults
  private let lock = NSLock()
  private let prefix = "comraid.sdk_config."

  init(suiteName: String? = nil) {
    defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
  }

  func save(_ configuration: ComRaidConfiguration) {
    lock.withLock {
      defaults.set(configuration.appId.trimmingCharacters(in: .whitespacesAndNewlines), forKey: prefix + "app_id")
      defaults.set(configuration.apiBaseURL.absoluteString, forKey: prefix + "api_base_url")
      defaults.set(configuration.apnsEnvironment.rawValue, forKey: prefix + "apns_environment")
      if let displayForeground = configuration.displayForegroundNotifications {
        defaults.set(displayForeground, forKey: prefix + "display_fg")
      } else {
        defaults.removeObject(forKey: prefix + "display_fg")
      }
      if let suite = configuration.storageSuiteName {
        defaults.set(suite, forKey: prefix + "storage_suite")
      } else {
        defaults.removeObject(forKey: prefix + "storage_suite")
      }
    }
  }

  func load() -> SdkPersistedConfig? {
    lock.withLock {
      guard let appId = defaults.string(forKey: prefix + "app_id")?
        .trimmingCharacters(in: .whitespacesAndNewlines),
        !appId.isEmpty else { return nil }
      let base = defaults.string(forKey: prefix + "api_base_url").flatMap(URL.init(string:))
        ?? URL(string: "https://api.comraid.io")!
      let envRaw = defaults.string(forKey: prefix + "apns_environment") ?? APNsEnvironment.sandbox.rawValue
      let env = APNsEnvironment(rawValue: envRaw) ?? .sandbox
      let suite = defaults.string(forKey: prefix + "storage_suite")
      let displayFg = defaults.object(forKey: prefix + "display_fg") == nil
        ? nil
        : defaults.bool(forKey: prefix + "display_fg")
      return SdkPersistedConfig(
        appId: appId,
        apiBaseURL: base,
        apnsEnvironment: env,
        storageSuiteName: suite,
        displayForegroundNotifications: displayFg
      )
    }
  }
}
