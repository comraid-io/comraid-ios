import Foundation

struct ComRaidPersistedState: Codable, Sendable {
  var schedules: [ComRaidScheduleRequest] = []
  var timers: [ComRaidTimer] = []
}

final class ComRaidStore: @unchecked Sendable {
  private let defaults: UserDefaults
  private let encoder = JSONEncoder()
  private let decoder = JSONDecoder()
  private let key = "comraid.state.v1"
  private let lock = NSLock()

  init(suiteName: String?) {
    defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
  }

  func read() -> ComRaidPersistedState {
    lock.withLock {
      guard let data = defaults.data(forKey: key) else { return ComRaidPersistedState() }
      return (try? decoder.decode(ComRaidPersistedState.self, from: data)) ?? ComRaidPersistedState()
    }
  }

  func write(_ state: ComRaidPersistedState) throws {
    try lock.withLock {
      let data = try encoder.encode(state)
      defaults.set(data, forKey: key)
    }
  }

  private let tokenDirtyKey = "comraid.token_dirty.v1"

  /// True when a push token update failed and must be retried (next foreground / launch).
  var isTokenDirty: Bool {
    lock.withLock { defaults.bool(forKey: tokenDirtyKey) }
  }

  func setTokenDirty(_ dirty: Bool) {
    lock.withLock {
      if dirty { defaults.set(true, forKey: tokenDirtyKey) } else { defaults.removeObject(forKey: tokenDirtyKey) }
    }
  }

  private let permissionStatusKey = "comraid.permission.authorization_status.v1"
  private let permissionEnabledKey = "comraid.permission.notifications_enabled.v1"

  /// Last permission snapshot successfully sent to ComRaid. Survives process death.
  func lastSyncedPermission() -> NotificationPermissionSnapshot? {
    lock.withLock {
      guard let raw = defaults.string(forKey: permissionStatusKey),
            let status = ComRaidAuthorizationStatus(rawValue: raw),
            defaults.object(forKey: permissionEnabledKey) != nil else { return nil }
      return NotificationPermissionSnapshot(
        authorizationStatus: status,
        notificationsEnabled: defaults.bool(forKey: permissionEnabledKey)
      )
    }
  }

  func rememberSyncedPermission(_ snapshot: NotificationPermissionSnapshot) {
    lock.withLock {
      defaults.set(snapshot.authorizationStatus.rawValue, forKey: permissionStatusKey)
      defaults.set(snapshot.notificationsEnabled, forKey: permissionEnabledKey)
    }
  }
}
