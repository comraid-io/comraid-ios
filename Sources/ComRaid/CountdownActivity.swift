import Foundation

#if canImport(ActivityKit)
import ActivityKit

/// The Live Activity ComRaid starts for a timer with `showCountdown`. A notification on iOS cannot
/// tick, so the countdown runs as a Live Activity (lock screen and Dynamic Island). The host app
/// draws it with `ComRaidCountdownLiveActivity` from the `ComRaidWidgets` product, added to its
/// Widget Extension.
@available(iOS 16.2, *)
public struct ComRaidCountdownAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable, Sendable {
    /// When the countdown ends, in Unix seconds. A plain number so a push payload can set it
    /// without depending on `Date` coding rules.
    public var endsAt: Double

    public init(endsAt: Double) {
      self.endsAt = endsAt
    }

    public var endDate: Date { Date(timeIntervalSince1970: endsAt) }
  }

  /// Your timer id (the notification id), so the SDK can find and end the right activity.
  public var timerId: String
  public var title: String
  public var body: String
  /// A `ComRaidCountdownStyle` raw value. Absent in pushes, which behave as `top`.
  public var style: String?

  public var restsAtZero: Bool { style == ComRaidCountdownStyle.rightSide.rawValue }

  public init(timerId: String, title: String, body: String, style: ComRaidCountdownStyle? = nil) {
    self.timerId = timerId
    self.title = title
    self.body = body
    self.style = style?.rawValue
  }
}
#endif

/// Starts and ends the on-screen countdown for a timer. A seam so tests do not need ActivityKit.
protocol CountdownActivityControlling: Sendable {
  /// Shows a ticking countdown. Returns false when it cannot (iOS before 16.2, Live Activities
  /// turned off, no Widget Extension): the ordinary notification at the end still fires.
  func start(id: String, title: String, body: String, endsAt: Date, style: ComRaidCountdownStyle) async -> Bool
  func end(id: String) async
  /// Ends countdowns whose time has passed. An activity cannot end itself while the app is not running.
  func endExpired(now: Date) async
}

/// The real controller: ActivityKit where it exists, nothing elsewhere.
struct SystemCountdownActivities: CountdownActivityControlling {
  func start(id: String, title: String, body: String, endsAt: Date, style: ComRaidCountdownStyle) async -> Bool {
    #if canImport(ActivityKit)
    if #available(iOS 16.2, *) {
      guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
      await end(id: id)
      let attributes = ComRaidCountdownAttributes(timerId: id, title: title, body: body, style: style)
      let state = ComRaidCountdownAttributes.ContentState(endsAt: endsAt.timeIntervalSince1970)
      do {
        _ = try Activity.request(
          attributes: attributes,
          content: ActivityContent(state: state, staleDate: endsAt),
          pushType: nil
        )
        return true
      } catch {
        return false
      }
    }
    #endif
    return false
  }

  func end(id: String) async {
    #if canImport(ActivityKit)
    if #available(iOS 16.2, *) {
      for activity in Activity<ComRaidCountdownAttributes>.activities where activity.attributes.timerId == id {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
    }
    #endif
  }

  func endExpired(now: Date) async {
    #if canImport(ActivityKit)
    if #available(iOS 16.2, *) {
      for activity in Activity<ComRaidCountdownAttributes>.activities
      where activity.content.state.endDate <= now {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
    }
    #endif
  }
}
