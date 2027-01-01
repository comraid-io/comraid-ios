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
  /// What this sample has seen succeed: the SDK has no public "am I registered" call.
  @Published var registered = UserDefaults.standard.bool(forKey: "registered") {
    didSet { UserDefaults.standard.set(registered, forKey: "registered") }
  }
  @Published var userId = UserDefaults.standard.string(forKey: "userId") {
    didSet { UserDefaults.standard.set(userId, forKey: "userId") }
  }
  @Published var configured = false
  @Published var notificationsEnabled = false
  @Published var timerState: ComRaidTimer.State?
  @Published var reminderPending = false

  @Published private(set) var foregroundChoice = ForegroundPreferences.choice
  @Published private(set) var foregroundSetting = ForegroundPreferences.setting
  /// The push shown in the example's own popup, or nil.
  @Published var popup: RemoteMessageEvent?

  private var setup: Task<Void, Never>?
  private var foregroundListener: ComRaidListenerToken?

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
        .init(
          appId: LocalConfig.appId,
          apiBaseURL: LocalConfig.apiBaseURL,
          storageSuiteName: appGroup,
          displayForegroundNotifications: foregroundSetting.value
        )
      )
      EventLog.add("configured, API \(LocalConfig.apiBaseURL.absoluteString)")
      configured = true
    } catch {
      EventLog.add("configure failed: \(error). Set COMRAID_APP_ID in Config/Local.xcconfig")
      return
    }

    await applyForegroundHandler()
    // Listeners are called off the main thread.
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

    await refresh()
    if UserDefaults.standard.bool(forKey: "showLocalAtLaunch") {
      // A separate task: the SDK calls wait for this setup to finish.
      Task { await showWithButtons() }
    }
    // APNs tokens can change, so ask again on every launch once permission is granted.
    if permission == ComRaidAuthorizationStatus.authorized.rawValue {
      UIApplication.shared.registerForRemoteNotifications()
    }
  }

  // MARK: Pushes that arrive while the app is open

  /// Adding a foreground listener means the app decides what to show, so "No handler" adds none.
  private func applyForegroundHandler() async {
    if let foregroundListener { await ComRaid.shared.removeForegroundMessageListener(foregroundListener) }
    foregroundListener = nil
    let choice = foregroundChoice
    guard choice != .noHandler else { return }
    foregroundListener = await ComRaid.shared.addForegroundMessageListener { event in
      Task { @MainActor in await AppModel.shared.handle(event, choice: choice) }
    }
  }

  private func handle(_ event: RemoteMessageEvent, choice: ForegroundChoice) async {
    received(event, foreground: true)
    switch choice {
    case .show:
      await run("presentNotification") { try await ComRaid.shared.presentNotification(event) }
    case .popup:
      popup = event
    case .local:
      await run("presentLocalNotification") {
        try await ComRaid.shared.presentLocalNotification(
          .init(id: "example-from-push", title: event.title ?? "New message", body: event.body ?? "Open the app")
        )
      }
    case .ignore, .noHandler:
      break
    }
  }

  func setForegroundChoice(_ choice: ForegroundChoice) async {
    foregroundChoice = choice
    ForegroundPreferences.choice = choice
    await ready()
    await applyForegroundHandler()
    EventLog.add("foreground handler: \(choice.label)")
  }

  /// A real app calls `configure` once. The example repeats it so you can try each value.
  func setForegroundSetting(_ setting: ForegroundSetting) async {
    foregroundSetting = setting
    ForegroundPreferences.setting = setting
    await run("displayForegroundNotifications: \(setting.label)") {
      try await ComRaid.shared.configure(
        .init(
          appId: LocalConfig.appId,
          apiBaseURL: LocalConfig.apiBaseURL,
          storageSuiteName: appGroup,
          displayForegroundNotifications: setting.value
        )
      )
    }
    // `configure` starts without an APNs token.
    if notificationsEnabled { UIApplication.shared.registerForRemoteNotifications() }
  }

  /// The SDK cannot see a tap in the app's own UI, so the app reports it as opened.
  func openPopup() async {
    guard let event = popup else { return }
    popup = nil
    guard let deliveryId = event.deliveryId, let token = event.attributionToken else { return }
    _ = await ComRaid.shared.acknowledgeOpened(deliveryId: deliveryId, attributionToken: token)
    EventLog.add("acknowledgeOpened: from the popup")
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
    if await run("register", { try await ComRaid.shared.register() }) { registered = true }
  }

  func login(externalUserId: String, jwt: String) async {
    let ok = await run("login") {
      try await ComRaid.shared.login(externalUserId: externalUserId, jwt: jwt.isEmpty ? nil : jwt)
    }
    if ok { userId = externalUserId }
  }

  func logout() async {
    if await run("logout", { try await ComRaid.shared.logout() }) { userId = nil }
  }

  func setAttribute(name: String, value: String) async {
    await run("setAttributes") {
      let attributes: [String: Any] = [name: value.isEmpty ? NSNull() : value]
      try await ComRaid.shared.setAttributes(attributes)
    }
  }

  func optOut() async {
    await run("optOut") { try await ComRaid.shared.optOut() }
  }

  func optIn() async {
    await run("optIn") { try await ComRaid.shared.optIn() }
  }

  func optOutInApp() async {
    await run("optOutInApp") { try await ComRaid.shared.optOutInApp() }
  }

  func optInInApp() async {
    await run("optInInApp") { try await ComRaid.shared.optInInApp() }
  }

  func refreshPermission() async {
    let capabilities = await ComRaid.shared.capabilities()
    permission = capabilities.authorizationStatus.rawValue
    notificationsEnabled = capabilities.notificationsEnabled
  }

  /// Re-reads what the screen shows from the SDK.
  func refresh() async {
    guard configured else { return }
    await refreshPermission()
    timerState = (try? await ComRaid.shared.timers())?.first { $0.id == Self.timerId }?.state
    reminderPending =
      (try? await ComRaid.shared.pendingSchedules())?.contains { $0.notification.id == Self.reminderId } ?? false
  }

  func reloadLog() {
    lines = EventLog.lines
  }

  // MARK: Local notifications and timers (the same calls as the Android example)

  private static let timerId = "example-countdown"
  private static let pinnedId = "example-pinned"
  private static let reminderId = "example-reminder"
  private static let buttonsId = "example-buttons"

  func showLocalNotification() async {
    await run("presentNotification") {
      try await ComRaid.shared.presentNotification(data: [
        "cr_title": "Local notification",
        "cr_body": "Tap to open comraidexample://orders/42",
        "cr_deep_link": "comraidexample://orders/42",
      ])
    }
  }

  /// A picture and the bundled `chime.caf`. The picture needs internet access.
  func showImageAndSound() async {
    await run("presentNotification: image and chime") {
      try await ComRaid.shared.presentNotification(data: [
        "cr_title": "Image and chime",
        "cr_body": "Long-press to see the picture",
        "cr_image_url": "https://comraid.io/og.png",
        "cr_sound": "chime.caf",
      ])
    }
  }

  /// The same content for "now" and "later". The tap is logged with its action id in `opened`.
  private static let quiz = ComRaidNotification(
    id: buttonsId,
    title: "Daily quiz",
    body: "Ten questions are waiting",
    userInfo: ["quiz_id": "42"],
    actions: [.init(id: "start_quiz", text: "Start quiz"), .init(id: "later", text: "Later")]
  )

  func showWithButtons() async {
    await run("presentLocalNotification") { try await ComRaid.shared.presentLocalNotification(Self.quiz) }
  }

  func scheduleWithButtons() async {
    await run("schedule: with buttons in 10 seconds") {
      try await ComRaid.shared.schedule(.init(notification: Self.quiz, triggerDate: Date().addingTimeInterval(10)))
    }
  }

  func removeWithButtons() async {
    await run("cancel with buttons") { try await ComRaid.shared.cancel(id: Self.buttonsId) }
  }

  func showPinned() async {
    await run("schedule pinned (iOS ignores pinning)") {
      try await ComRaid.shared.schedule(.init(
        notification: .init(id: Self.pinnedId, title: "Pinned notification", body: "Stays until removed", pinned: true),
        triggerDate: Date().addingTimeInterval(1)
      ))
    }
  }

  func removePinned() async {
    await run("cancel pinned") { try await ComRaid.shared.cancel(id: Self.pinnedId) }
  }

  func startTimer(seconds: TimeInterval, showCountdown: Bool, style: ComRaidCountdownStyle) async {
    await run("startTimer: \(Int(seconds)) seconds") {
      try await ComRaid.shared.startTimer(
        id: Self.timerId,
        duration: seconds,
        notification: .init(id: Self.timerId, title: "Timer", body: "Time is up"),
        showCountdown: showCountdown,
        countdownStyle: style
      )
    }
  }

  func pauseTimer() async {
    await run("pauseTimer") { try await ComRaid.shared.pauseTimer(id: Self.timerId) }
  }

  func resumeTimer() async {
    await run("resumeTimer") { try await ComRaid.shared.resumeTimer(id: Self.timerId) }
  }

  func cancelTimer() async {
    await run("cancelTimer") { try await ComRaid.shared.cancelTimer(id: Self.timerId) }
  }

  func scheduleReminder(minutes: Int) async {
    await run("schedule: in \(minutes) min") {
      try await ComRaid.shared.schedule(.init(
        notification: .init(id: Self.reminderId, title: "Reminder", body: "Scheduled \(minutes) min ago"),
        triggerDate: Date().addingTimeInterval(TimeInterval(minutes * 60))
      ))
    }
  }

  func cancelReminder() async {
    await run("cancel reminder") { try await ComRaid.shared.cancel(id: Self.reminderId) }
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

  /// Runs an SDK call, logs the outcome and refreshes the screen. Returns whether it succeeded.
  @discardableResult
  private func run(_ name: String, _ work: () async throws -> Void) async -> Bool {
    await ready()
    var ok = true
    do {
      try await work()
      EventLog.add("\(name): ok")
    } catch {
      ok = false
      EventLog.add("\(name) failed: \(error)")
    }
    await refresh()
    return ok
  }
}
