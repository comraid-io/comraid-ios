import Foundation

#if canImport(ActivityKit)
import ActivityKit

/// The one Live Activity type the SDK ships for your own activities. Its fixed part (`data`) and its
/// changing part (`ContentState.data`) are free-form JSON, so you write only the layout. Add a
/// widget for it to your Widget Extension (the `ComRaidWidgets` product has a ready one,
/// `ComRaidGenericLiveActivity`, or draw your own with `ActivityConfiguration(for:)`).
///
/// The `content_state` you send in `POST /activities/{id}/updates` is the content state as it is:
/// its JSON keys are the keys `ContentState.data` holds.
@available(iOS 16.2, *)
public struct ComRaidActivityAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable, Sendable {
    /// What changes: the JSON your server sends as `content_state`.
    public var data: ComRaidJSONObject

    public init(data: ComRaidJSONObject) {
      self.data = data
    }

    // Flat on the wire: `{"status": "on_the_way"}`, not `{"data": {...}}`.
    public init(from decoder: Decoder) throws {
      data = try ComRaidJSONObject(from: decoder)
    }

    public func encode(to encoder: Encoder) throws {
      try data.encode(to: encoder)
    }
  }

  /// Your activity id, the same one you use in the ComRaid API.
  public var activityId: String
  /// The kind of activity, for example `delivery`. One layout can switch on it.
  public var type: String
  /// What never changes for this activity.
  public var data: ComRaidJSONObject

  public init(activityId: String, type: String, data: ComRaidJSONObject = ComRaidJSONObject()) {
    self.activityId = activityId
    self.type = type
    self.data = data
  }
}
#endif

/// Why a generic Live activity could not be started or updated. Each case says what to fix.
public enum ComRaidActivityError: Error, Equatable, Sendable, LocalizedError {
  /// iOS before 16.2, or a platform without ActivityKit.
  case unsupported
  /// The person turned Live Activities off for the app (Settings), or the app has no
  /// `NSSupportsLiveActivities`.
  case disabled
  case invalidActivityId
  case invalidActivityType
  /// Apple allows about 4 KB for the attributes and the state together.
  case tooLarge(bytes: Int)
  case invalidData(String)
  /// No running generic activity has this id.
  case notRunning(id: String)
  case startFailed(String)

  public var errorDescription: String? {
    switch self {
    case .unsupported:
      return "Live activities need iOS 16.2 or later."
    case .disabled:
      return "Live Activities are turned off for this app. Turn them on in Settings, and make sure "
        + "NSSupportsLiveActivities is YES in the app's Info.plist."
    case .invalidActivityId:
      return "The activity id must be 1 to 128 characters of letters, digits and . _ : -"
    case .invalidActivityType:
      return "The activity type must be 1 to 64 characters of letters, digits and . _ : -"
    case .tooLarge(let bytes):
      return "The attributes and content are \(bytes) bytes. Apple allows about 4096 for both together."
    case .invalidData(let reason):
      return reason
    case .notRunning(let id):
      return "No running activity has the id \(id)."
    case .startFailed(let reason):
      return "iOS refused to start the Live activity: \(reason)"
    }
  }
}

/// A generic activity that is already running, handed to the tracker.
struct RunningGenericActivity: Sendable {
  let id: String
  let type: String
  let handle: any LiveActivityHandle
}

/// Starts, updates and lists generic activities. A seam so tests do not need ActivityKit.
protocol GenericActivityControlling: Sendable {
  /// Whether the person allows Live Activities for this app.
  var areActivitiesEnabled: Bool { get }
  func start(
    id: String, type: String, attributes: ComRaidJSONObject, content: ComRaidJSONObject, staleDate: Date?
  ) async throws -> any LiveActivityHandle
  func update(id: String, content: ComRaidJSONObject, staleDate: Date?) async throws
  /// The generic activities still running, for re-attaching after the app was relaunched.
  func running() async -> [RunningGenericActivity]
}

/// The real controller: ActivityKit where it exists, nothing elsewhere.
struct SystemGenericActivities: GenericActivityControlling {
  var areActivitiesEnabled: Bool {
    #if canImport(ActivityKit)
    if #available(iOS 16.2, *) { return ActivityAuthorizationInfo().areActivitiesEnabled }
    #endif
    return false
  }

  func start(
    id: String, type: String, attributes: ComRaidJSONObject, content: ComRaidJSONObject, staleDate: Date?
  ) async throws -> any LiveActivityHandle {
    #if canImport(ActivityKit)
    guard #available(iOS 16.2, *) else { throw ComRaidActivityError.unsupported }
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { throw ComRaidActivityError.disabled }
    do {
      let activity = try Activity.request(
        attributes: ComRaidActivityAttributes(activityId: id, type: type, data: attributes),
        content: ActivityContent(state: .init(data: content), staleDate: staleDate),
        pushType: .token
      )
      return ActivityKitHandle(activity: activity)
    } catch {
      throw ComRaidActivityError.startFailed(String(describing: error))
    }
    #else
    throw ComRaidActivityError.unsupported
    #endif
  }

  func update(id: String, content: ComRaidJSONObject, staleDate: Date?) async throws {
    #if canImport(ActivityKit)
    guard #available(iOS 16.2, *) else { throw ComRaidActivityError.unsupported }
    guard let activity = Activity<ComRaidActivityAttributes>.activities.first(where: { $0.attributes.activityId == id })
    else { throw ComRaidActivityError.notRunning(id: id) }
    await activity.update(ActivityContent(state: .init(data: content), staleDate: staleDate))
    #else
    throw ComRaidActivityError.unsupported
    #endif
  }

  func running() async -> [RunningGenericActivity] {
    #if canImport(ActivityKit)
    guard #available(iOS 16.2, *) else { return [] }
    return Activity<ComRaidActivityAttributes>.activities.map {
      RunningGenericActivity(id: $0.attributes.activityId, type: $0.attributes.type, handle: ActivityKitHandle(activity: $0))
    }
    #else
    return []
    #endif
  }
}

extension ComRaid {
  /// Letters, digits and `. _ : -`, the same rule the server applies.
  static func validateActivityIdentifier(_ value: String, maxLength: Int, error: ComRaidActivityError) throws {
    guard (1...maxLength).contains(value.count),
      value.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ".:_-".unicodeScalars.contains($0)) })
    else { throw error }
  }

  /// Start a generic Live activity from the app and tell ComRaid about it, so your server can update
  /// and end it through the API (`POST /activities/{id}/updates`).
  ///
  /// `attributes` is what never changes (an order number); `content` is the first state, with the same
  /// keys your server will send as `content_state`. Starting an id that is already running returns it
  /// unchanged. Needs iOS 16.2, Live Activities on for the app, and a widget for
  /// `ComRaidActivityAttributes` in your Widget Extension. Safe before the Contact is logged in: the
  /// token is sent once they are.
  @discardableResult
  public func startActivity(
    id: String,
    type: String,
    attributes: ComRaidJSONObject = ComRaidJSONObject(),
    content: ComRaidJSONObject,
    staleDate: Date? = nil
  ) async throws -> ComRaidTrackedActivity {
    _ = try requireConfigured()
    try Self.validateActivityIdentifier(id, maxLength: 128, error: .invalidActivityId)
    try Self.validateActivityIdentifier(type, maxLength: 64, error: .invalidActivityType)
    let size = try JSONEncoder().encode(attributes).count + JSONEncoder().encode(content).count
    guard size <= 4096 else { throw ComRaidActivityError.tooLarge(bytes: size) }
    if let running = await trackedActivities().first(where: { $0.id == id }) { return running }
    let handle = try await genericActivities.start(
      id: id, type: type, attributes: attributes, content: content, staleDate: staleDate)
    await track(handle: handle, id: id, type: type)
    return ComRaidTrackedActivity(id: id, type: type)
  }

  /// Change a running generic activity from the app, with no server call. Throws `notRunning` for an
  /// id that is not running.
  public func updateActivity(id: String, content: ComRaidJSONObject, staleDate: Date? = nil) async throws {
    _ = try requireConfigured()
    let size = try JSONEncoder().encode(content).count
    guard size <= 4096 else { throw ComRaidActivityError.tooLarge(bytes: size) }
    try await genericActivities.update(id: id, content: content, staleDate: staleDate)
  }

  /// Whether the person allows Live Activities for this app (iOS 16.2 and later).
  public var areLiveActivitiesEnabled: Bool { genericActivities.areActivitiesEnabled }

  /// Track the generic activities that outlived the app. Runs on its own when the SDK is configured,
  /// so the host makes no call at launch for them.
  func attachRunningGenericActivities() async {
    for activity in await genericActivities.running() {
      await track(handle: activity.handle, id: activity.id, type: activity.type)
    }
  }
}
