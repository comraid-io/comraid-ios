import Foundation

public enum APNsEnvironment: String, Sendable, Equatable {
  case sandbox
  case production
}

public struct ComRaidConfiguration: Sendable, Equatable {
  /// Publishable App ID (`cr_app_…`). Required for mobile API authentication.
  public var appId: String
  /// API base URL. Defaults to the hosted ComRaid API.
  public var apiBaseURL: URL
  /// APNs host for Subscription register / token replace.
  /// When omitted at init, the SDK detects sandbox vs production from the
  /// provisioning profile (simulator → sandbox; App Store / TestFlight → production).
  public var apnsEnvironment: APNsEnvironment
  public var storageSuiteName: String?
  /**
   Whether a push shows by itself while the app is open. Not set (`nil`, the default): it shows,
   unless the app added a foreground message listener, which then decides what to show.
   `true` always shows it, `false` never does. `presentNotification`, Local notifications and
   pushes that arrive while the app is not open ignore this setting.
   */
  public var displayForegroundNotifications: Bool?

  public init(
    appId: String,
    apiBaseURL: URL = URL(string: "https://api.comraid.io")!,
    apnsEnvironment: APNsEnvironment? = nil,
    storageSuiteName: String? = nil,
    displayForegroundNotifications: Bool? = nil
  ) {
    self.appId = appId
    self.apiBaseURL = apiBaseURL
    self.apnsEnvironment = apnsEnvironment ?? APNsEnvironmentDetector.detect()
    self.storageSuiteName = storageSuiteName
    self.displayForegroundNotifications = displayForegroundNotifications
  }
}

/// Action button on a Local notification. `icon` is stored for Android parity; iOS ignores it.
public struct ComRaidNotificationAction: Codable, Sendable, Equatable {
  public var id: String
  public var text: String
  public var icon: String?

  public init(id: String, text: String, icon: String? = nil) {
    self.id = id
    self.text = text
    self.icon = icon
  }
}

public struct ComRaidNotification: Codable, Sendable, Equatable {
  public var id: String
  public var title: String
  public var body: String
  public var subtitle: String?
  public var sound: String?
  public var categoryIdentifier: String?
  public var userInfo: [String: String]
  /// Action buttons shown with the Local notification (at most 3).
  public var actions: [ComRaidNotificationAction]
  /// Asks for a Pinned Notification. Accepted for parity with Android; iOS ignores it.
  public var pinned: Bool
  /// How long a pinned notification stays pinned, in seconds. Default 8 hours, at most 24 hours.
  public var pinnedDuration: TimeInterval

  public static let defaultPinnedDuration: TimeInterval = 8 * 60 * 60
  public static let maxPinnedDuration: TimeInterval = 24 * 60 * 60

  public init(
    id: String,
    title: String,
    body: String,
    subtitle: String? = nil,
    sound: String? = "default",
    categoryIdentifier: String? = nil,
    userInfo: [String: String] = [:],
    actions: [ComRaidNotificationAction] = [],
    pinned: Bool = false,
    pinnedDuration: TimeInterval = ComRaidNotification.defaultPinnedDuration
  ) {
    self.id = id
    self.title = title
    self.body = body
    self.subtitle = subtitle
    self.sound = sound
    self.categoryIdentifier = categoryIdentifier
    self.userInfo = userInfo
    self.actions = actions
    self.pinned = pinned
    self.pinnedDuration = pinnedDuration
  }

  /// Schedules and timers persisted by earlier SDK versions have no pinned fields or actions.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    id = try values.decode(String.self, forKey: .id)
    title = try values.decode(String.self, forKey: .title)
    body = try values.decode(String.self, forKey: .body)
    subtitle = try values.decodeIfPresent(String.self, forKey: .subtitle)
    sound = try values.decodeIfPresent(String.self, forKey: .sound)
    categoryIdentifier = try values.decodeIfPresent(String.self, forKey: .categoryIdentifier)
    userInfo = try values.decode([String: String].self, forKey: .userInfo)
    actions = try values.decodeIfPresent([ComRaidNotificationAction].self, forKey: .actions) ?? []
    pinned = try values.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
    pinnedDuration = try values.decodeIfPresent(TimeInterval.self, forKey: .pinnedDuration)
      ?? Self.defaultPinnedDuration
  }
}

public struct ComRaidScheduleRequest: Codable, Sendable, Equatable {
  public var notification: ComRaidNotification
  public var triggerDate: Date

  public init(notification: ComRaidNotification, triggerDate: Date) {
    self.notification = notification
    self.triggerDate = triggerDate
  }
}

public struct ComRaidCapabilities: Sendable, Equatable {
  public var authorizationStatus: ComRaidAuthorizationStatus
  public var notificationsEnabled: Bool
  public var liveActivitiesEnabled: Bool

  public init(
    authorizationStatus: ComRaidAuthorizationStatus, notificationsEnabled: Bool, liveActivitiesEnabled: Bool = false
  ) {
    self.authorizationStatus = authorizationStatus
    self.notificationsEnabled = notificationsEnabled
    self.liveActivitiesEnabled = liveActivitiesEnabled
  }
}

public enum ComRaidAuthorizationStatus: String, Sendable, Equatable {
  case notDetermined
  case denied
  case authorized
  case provisional
  case ephemeral
  case unknown
}

/// Where a countdown rests. The same names as Android's `CountdownStyle`.
public enum ComRaidCountdownStyle: String, Codable, Sendable {
  /// The countdown ends with the timer's own notification. It reads "Time's up" at zero.
  case top
  /// The countdown stays at 00:00 until the person taps it, swipes it away or opens the app.
  /// No second notification is posted.
  case rightSide
}

public struct ComRaidTimer: Codable, Sendable, Equatable {
  public enum State: String, Codable, Sendable { case running, paused, cancelled, completed }

  public var id: String
  public var notification: ComRaidNotification
  public var state: State
  public var targetDate: Date?
  public var remainingDuration: TimeInterval
  /// Whether the timer shows a ticking countdown (a Live Activity on iOS).
  public var showCountdown: Bool
  /// How the countdown rests at zero.
  public var countdownStyle: ComRaidCountdownStyle

  public init(
    id: String,
    notification: ComRaidNotification,
    state: State,
    targetDate: Date?,
    remainingDuration: TimeInterval,
    showCountdown: Bool = false,
    countdownStyle: ComRaidCountdownStyle = .top
  ) {
    self.id = id
    self.notification = notification
    self.state = state
    self.targetDate = targetDate
    self.remainingDuration = remainingDuration
    self.showCountdown = showCountdown
    self.countdownStyle = countdownStyle
  }

  private enum CodingKeys: String, CodingKey {
    case id, notification, state, targetDate, remainingDuration, showCountdown, countdownStyle
  }

  /// A timer saved by an earlier version has no `showCountdown`.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    notification = try container.decode(ComRaidNotification.self, forKey: .notification)
    state = try container.decode(State.self, forKey: .state)
    targetDate = try container.decodeIfPresent(Date.self, forKey: .targetDate)
    remainingDuration = try container.decode(TimeInterval.self, forKey: .remainingDuration)
    showCountdown = try container.decodeIfPresent(Bool.self, forKey: .showCountdown) ?? false
    countdownStyle = try container.decodeIfPresent(ComRaidCountdownStyle.self, forKey: .countdownStyle) ?? .top
  }
}

public enum ComRaidError: Error, Sendable, Equatable {
  case notConfigured
  case notReady
  case invalidIdentifier
  case invalidConfiguration(String)
  case triggerMustBeInFuture
  case timerNotFound
  case timerNotPaused
  case persistenceFailed
  case apiError(String)
  /// APNs device token did not arrive before `register(tokenWaitTimeout:)` elapsed.
  case tokenTimeout
  /// A pinned duration or countdown outside its allowed range (at most 24 hours).
  case invalidDuration(String)
}

extension ComRaidError {
  /// RN / ObjC bridge: promise reject code is the NSError domain (`RNComraidReject`).
  public func asNSError() -> NSError {
    let domain: String
    switch self {
    case .tokenTimeout:
      domain = "tokenTimeout"
    default:
      domain = "ComRaidError"
    }
    return NSError(
      domain: domain,
      code: nsErrorCode,
      userInfo: [NSLocalizedDescriptionKey: localizedDescription]
    )
  }

  private var nsErrorCode: Int {
    switch self {
    case .notConfigured: return 1
    case .notReady: return 2
    case .invalidIdentifier: return 3
    case .invalidConfiguration: return 4
    case .triggerMustBeInFuture: return 5
    case .timerNotFound: return 6
    case .timerNotPaused: return 7
    case .persistenceFailed: return 8
    case .apiError: return 9
    case .tokenTimeout: return 10
    case .invalidDuration: return 11
    }
  }

  private var localizedDescription: String {
    switch self {
    case .notConfigured:
      return "ComRaid is not configured"
    case .notReady:
      return "ComRaid is not ready"
    case .invalidIdentifier:
      return "Invalid identifier"
    case .invalidConfiguration(let message):
      return message
    case .triggerMustBeInFuture:
      return "Trigger must be in the future"
    case .timerNotFound:
      return "Timer not found"
    case .timerNotPaused:
      return "Timer is not paused"
    case .persistenceFailed:
      return "Persistence failed"
    case .apiError(let message):
      return message
    case .tokenTimeout:
      return "Timed out waiting for the APNs device token. Check that the app forwards the token from "
        + "application(_:didRegisterForRemoteNotificationsWithDeviceToken:) to ComRaid.shared.setAPNsDeviceToken(_:), "
        + "that the Push Notifications capability (aps-environment entitlement) is enabled, "
        + "that you are not on a Simulator without push support, and that the device has a network connection."
    case .invalidDuration(let message):
      return message
    }
  }
}

/**
 Subscription / Contact Properties sent on register, token refresh, and session.
 The SDK fills these automatically; `setDeviceProperties` overrides individual
 fields (non-nil wins) for the next outbound call.
 */
public struct DeviceProperties: Sendable, Equatable {
  public var appVersion: String?
  public var sdkVersion: String?
  public var model: String?
  public var os: String?
  public var osVersion: String?
  public var locale: String?
  public var timezone: String?
  public var language: String?
  public var country: String?
  public var extras: [String: String]
  /// `true` when running on the Simulator or as an iOS app on a Mac. Sent as `device.is_emulator`;
  /// `nil` (the default) on real devices, so their payload is unchanged.
  public var isEmulator: Bool?

  public init(
    appVersion: String? = nil,
    sdkVersion: String? = nil,
    model: String? = nil,
    os: String? = nil,
    osVersion: String? = nil,
    locale: String? = nil,
    timezone: String? = nil,
    language: String? = nil,
    country: String? = nil,
    extras: [String: String] = [:],
    isEmulator: Bool? = nil
  ) {
    self.appVersion = appVersion
    self.sdkVersion = sdkVersion
    self.model = model
    self.os = os
    self.osVersion = osVersion
    self.locale = locale
    self.timezone = timezone
    self.language = language
    self.country = country
    self.extras = extras
    self.isEmulator = isEmulator
  }
}
