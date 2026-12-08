import ComRaid
import SwiftUI
import UIKit

/// Values from `Config/Local.xcconfig`, passed through Info.plist.
enum LocalConfig {
  static let appId = string("ComRaidAppID")
  static let apiBaseURL = URL(string: string("ComRaidAPIBaseURL")) ?? URL(string: "http://localhost:8080")!

  private static func string(_ key: String) -> String {
    (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

@MainActor
final class AppModel: ObservableObject {
  static let shared = AppModel()

  @Published var lines = EventLog.lines
  @Published var permission = "unknown"
  @Published var deepLink: String?
  /// Delivery id of the last received or opened push, used by "Remove push".
  @Published var lastDeliveryId = ""

  private var setup: Task<Void, Never>?

  /// Configure the SDK and attach listeners. Called once, at launch.
  func start() {
    NotificationCenter.default.addObserver(forName: EventLog.changed, object: nil, queue: .main) { _ in
      MainActor.assumeIsolated { AppModel.shared.reloadLog() }
    }
    setup = Task { await configure() }
  }

  /// Await before using the SDK from a delegate callback, which can run before `configure` finishes.
  func ready() async {
    await setup?.value
  }

  private func configure() async {
    do {
      try await ComRaid.shared.configure(
        .init(appId: LocalConfig.appId, apiBaseURL: LocalConfig.apiBaseURL, storageSuiteName: appGroup)
      )
      EventLog.add("configured, API \(LocalConfig.apiBaseURL.absoluteString)")
    } catch {
      EventLog.add("configure failed: \(error). Set COMRAID_APP_ID in Config/Local.xcconfig")
      return
    }

    // Listeners are called off the main thread.
    await ComRaid.shared.addForegroundMessageListener { event in
      Task { @MainActor in AppModel.shared.received(event, foreground: true) }
    }
    await ComRaid.shared.addBackgroundMessageListener { event in
      Task { @MainActor in AppModel.shared.received(event, foreground: false) }
    }
    await ComRaid.shared.addNotificationOpenedListener { event in
      Task { @MainActor in AppModel.shared.opened(event) }
    }
    await ComRaid.shared.addTokenRefreshListener { token in
      EventLog.add("token: \(token.prefix(12))…")
    }
    if let event = await ComRaid.shared.getInitialNotification() {
      opened(event)
    }

    await refreshPermission()
    // APNs tokens can change, so ask again on every launch once permission is granted.
    if permission == ComRaidAuthorizationStatus.authorized.rawValue {
      UIApplication.shared.registerForRemoteNotifications()
    }
  }

  // MARK: Actions

  func requestPermission() async {
    await run("requestPermission") {
      // Also calls registerForRemoteNotifications() when granted.
      let granted = try await ComRaid.shared.requestPermission()
      EventLog.add("permission granted: \(granted)")
    }
    await refreshPermission()
  }

  /// Ask APNs for the token again; `didRegister…` forwards it to the SDK and registers.
  func registerForRemoteNotifications() {
    EventLog.add("asking APNs for a token")
    UIApplication.shared.registerForRemoteNotifications()
  }

  func register() async {
    await run("register") { try await ComRaid.shared.register() }
  }

  func login(externalUserId: String, jwt: String) async {
    await run("login") {
      try await ComRaid.shared.login(externalUserId: externalUserId, jwt: jwt.isEmpty ? nil : jwt)
    }
  }

  func logout() async {
    await run("logout") { try await ComRaid.shared.logout() }
  }

  func optOut() async {
    await run("optOut") { try await ComRaid.shared.optOut() }
  }

  func optIn() async {
    await run("optIn") { try await ComRaid.shared.optIn() }
  }

  func refreshPermission() async {
    permission = await ComRaid.shared.capabilities().authorizationStatus.rawValue
  }

  func reloadLog() {
    lines = EventLog.lines
  }

  // MARK: Countdown and Pinned (iOS draws the countdown as a Live Activity; pinned is ignored)

  private static let timerId = "example.countdown"
  private static let pinnedId = "example.pinned"

  func startCountdownTimer() async {
    await run("startTimer showCountdown (fires in 2 min)") {
      try await ComRaid.shared.startTimer(
        id: Self.timerId,
        duration: 120,
        notification: .init(id: Self.timerId, title: "Time's up", body: "The countdown timer finished."),
        showCountdown: true
      )
    }
  }

  func schedulePinned() async {
    await run("schedule pinned (fires in 5 s)") {
      try await ComRaid.shared.schedule(.init(
        notification: .init(
          id: Self.pinnedId, title: "Pinned", body: "iOS ignores pinning and shows an ordinary notification.", pinned: true
        ),
        triggerDate: Date().addingTimeInterval(5)
      ))
    }
  }

  func removeLocalNotifications() async {
    await run("cancel local notifications") {
      try await ComRaid.shared.cancel(id: Self.timerId)
      try await ComRaid.shared.cancel(id: Self.pinnedId)
    }
  }

  func removePush() async {
    let id = lastDeliveryId
    await run("removeNotification \(id.prefix(8))") { await ComRaid.shared.removeNotification(id: id) }
  }

  // MARK: Notifications

  private func received(_ event: RemoteMessageEvent, foreground: Bool) {
    if let id = event.deliveryId { lastDeliveryId = id }
    EventLog.add("received (\(foreground ? "foreground" : "background")): \(describe(event))")
  }

  private func opened(_ event: RemoteMessageEvent) {
    EventLog.add("opened: \(describe(event))")
    // The SDK never opens links itself: the app routes them.
    if let link = event.deepLink { open(deepLink: link) }
  }

  /// A real app would navigate to a screen here. The example shows the link, and does not
  /// hand arbitrary URLs from a payload to the system.
  func open(deepLink link: String) {
    EventLog.add("deep link: \(link)")
    deepLink = link
  }

  private func describe(_ event: RemoteMessageEvent) -> String {
    var parts = ["title=\(event.title ?? "-")"]
    if let id = event.deliveryId { parts.append("delivery=\(id.prefix(8))") }
    if let end = event.countdownEndsAt { parts.append("countdownEndsAt=\(end.formatted())") }
    if let until = event.pinnedUntil { parts.append("pinnedUntil=\(until.formatted())") }
    if let action = event.actionId { parts.append("action=\(action)") }
    if !event.data.isEmpty { parts.append("data=\(event.data)") }
    return parts.joined(separator: " ")
  }

  private func run(_ name: String, _ work: () async throws -> Void) async {
    await ready()
    do {
      try await work()
      EventLog.add("\(name): ok")
    } catch {
      EventLog.add("\(name) failed: \(error)")
    }
  }
}
