import Foundation
import UserNotifications

/// Immutable UNNotificationRequest crossing a Task boundary (not marked Sendable by Apple).
private struct SendableUNNotificationRequest: @unchecked Sendable {
  let request: UNNotificationRequest
  init(_ request: UNNotificationRequest) { self.request = request }
}

@objc(ComraidBridge)
public final class ComRaidObjCBridge: NSObject, @unchecked Sendable {
  @objc public static let shared = ComRaidObjCBridge()

  private override init() {}

  private var eventEmitter: (@Sendable (String, NSDictionary) -> Void)?
  private var foregroundToken: ComRaidListenerToken?
  private var backgroundToken: ComRaidListenerToken?
  private var openedToken: ComRaidListenerToken?
  private var tokenRefreshToken: ComRaidListenerToken?
  private let listenerLock = NSLock()
  private var inAppListenerToken: ComRaidListenerToken?
  private var inAppAttachTask: Task<Void, Never>?
  /// Handles of messages a JS presenter was asked to draw, keyed by message id until dismissed.
  private var inAppHandles: [String: any InAppMessageHandle] = [:]

  @objc public func configure(
    appId: String,
    apiBaseURL: String?,
    apnsEnvironment: String?,
    storageSuiteName: String?,
    displayForegroundNotifications: Bool,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    configure(
      appId: appId,
      apiBaseURL: apiBaseURL,
      apnsEnvironment: apnsEnvironment,
      storageSuiteName: storageSuiteName,
      displayForeground: displayForegroundNotifications,
      completion: completion
    )
  }

  private func configure(
    appId: String,
    apiBaseURL: String?,
    apnsEnvironment: String?,
    storageSuiteName: String?,
    displayForeground: Bool?,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    let configuredSuite = storageSuiteName?.isEmpty == false
      ? storageSuiteName
      : (Bundle.main.object(forInfoDictionaryKey: "ComRaidStorageSuiteName") as? String)
    let env: APNsEnvironment?
    let trimmed = apnsEnvironment?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if trimmed.isEmpty {
      env = nil
    } else {
      switch trimmed {
      case "sandbox": env = .sandbox
      case "production": env = .production
      default:
        completion(NSError(
          domain: "ComRaid",
          code: 1004,
          userInfo: [NSLocalizedDescriptionKey: "apnsEnvironment must be sandbox or production"]
        ))
        return
      }
    }
    let baseURL = apiBaseURL.flatMap { URL(string: $0) } ?? URL(string: "https://api.comraid.io")!
    Task {
      do {
        try await ComRaid.shared.configure(
          .init(
            appId: appId,
            apiBaseURL: baseURL,
            apnsEnvironment: env,
            storageSuiteName: configuredSuite,
            displayForegroundNotifications: displayForeground
          )
        )
        self.attachReceiveListenersIfNeeded()
        completion(nil)
      } catch {
        completion(error as NSError)
      }
    }
  }

  /// Configure with `displayForegroundNotifications` not set, which is not the same as `true`.
  @objc public func configure(
    appId: String,
    apiBaseURL: String?,
    apnsEnvironment: String?,
    storageSuiteName: String?,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    configure(
      appId: appId,
      apiBaseURL: apiBaseURL,
      apnsEnvironment: apnsEnvironment,
      storageSuiteName: storageSuiteName,
      displayForeground: nil,
      completion: completion
    )
  }

  /**
   RN / ObjC hosts set this to receive `comraid_message`, `comraid_background_message`,
   `comraid_notification_opened`, and `comraid_token_refresh` payloads.
   */
  @objc public func setEventEmitter(_ emitter: (@Sendable (String, NSDictionary) -> Void)?) {
    listenerLock.withLock { eventEmitter = emitter }
    // A new or gone JavaScript side has no handlers until it says so.
    RemoteReceiveHub.shared.setWrapperHandlerRegistered(false)
    if emitter != nil {
      attachReceiveListenersIfNeeded()
      attachInAppListenerIfNeeded()
    }
  }

  /// Test seam: clear everything this bridge holds, so tests do not leak into each other.
  func resetForTests() {
    listenerLock.withLock {
      eventEmitter = nil
      foregroundToken = nil
      backgroundToken = nil
      openedToken = nil
      tokenRefreshToken = nil
      inAppListenerToken = nil
      inAppAttachTask = nil
      inAppHandles = [:]
    }
  }

  /// Test seam: wait until the In-app listener is registered with the SDK.
  func settleForTests() async {
    let task = listenerLock.withLock { inAppAttachTask }
    await task?.value
  }

  @objc public func getToken(
    completion: @escaping @Sendable (String?, NSError?) -> Void
  ) {
    Task {
      do {
        completion(try await ComRaid.shared.getToken(), nil)
      } catch {
        completion(nil, error as NSError)
      }
    }
  }

  @objc public func getInitialNotification(
    completion: @escaping @Sendable (NSDictionary?, NSError?) -> Void
  ) {
    Task {
      let event = await ComRaid.shared.getInitialNotification()
      completion(event.map { Self.remoteMessageDictionary($0) }, nil)
    }
  }

  @objc public func presentNotification(
    messageJson: String,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    Task {
      do {
        let event = try Self.parseRemoteMessage(messageJson)
        try await ComRaid.shared.presentNotification(event)
        completion(nil)
      } catch {
        completion(error as NSError)
      }
    }
  }

  /// Notification Service Extension helper; see `RemoteNotificationDisplay.enrich(_:storageSuiteName:)`.
  @objc public func enrichNotificationRequest(
    _ request: UNNotificationRequest,
    completion: @escaping @Sendable (UNNotificationContent) -> Void
  ) {
    enrichNotificationRequest(request, storageSuiteName: nil, completion: completion)
  }

  /// NSE helper with App Group suite so delivered ACK can read shared SDK config.
  @objc public func enrichNotificationRequest(
    _ request: UNNotificationRequest,
    storageSuiteName: String?,
    completion: @escaping @Sendable (UNNotificationContent) -> Void
  ) {
    // UNNotificationRequest is immutable but not Sendable; box it so the Task
    // closure does not trip Swift 6 region isolation ("accessible to current task").
    let boxed = SendableUNNotificationRequest(request)
    let suite = storageSuiteName?.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedSuite = (suite?.isEmpty == false) ? suite : nil
    Task {
      completion(await RemoteNotificationDisplay.enrich(boxed.request, storageSuiteName: resolvedSuite))
    }
  }

  @objc public func setBackgroundHandlerRegistered(
    _ registered: Bool,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    Task {
      await ComRaid.shared.setBackgroundHandlerRegistered(registered)
      completion(nil)
    }
  }

  /**
   Tells the SDK whether the wrapper's developer has a foreground handler (`onMessage`). The bridge's
   own listener only forwards events, so it does not count as one.
   */
  @objc public func setForegroundHandlerRegistered(
    _ registered: Bool,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    RemoteReceiveHub.shared.setWrapperHandlerRegistered(registered)
    completion(nil)
  }

  @objc public func handleRemoteNotification(
    userInfo: NSDictionary,
    appInForeground: Bool,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    let data = PushPayload.fromUserInfo(Self.anyHashableDictionary(userInfo))
    Task {
      await ComRaid.shared.handleRemoteNotification(data: data, appInForeground: appInForeground)
      completion(nil)
    }
  }

  @objc public func presentationOptions(
    forUserInfo userInfo: NSDictionary,
    completion: @escaping @Sendable (UInt, NSError?) -> Void
  ) {
    let data = PushPayload.fromUserInfo(Self.anyHashableDictionary(userInfo))
    Task {
      let options = await ComRaid.shared.presentationOptions(forData: data)
      completion(options.rawValue, nil)
    }
  }

  @objc public func handleNotificationResponse(
    userInfo: NSDictionary,
    actionIdentifier: String,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    let data = PushPayload.fromUserInfo(Self.anyHashableDictionary(userInfo))
    let actionId: String? = {
      switch actionIdentifier {
      case UNNotificationDefaultActionIdentifier, UNNotificationDismissActionIdentifier:
        return nil
      default:
        return actionIdentifier.isEmpty ? nil : actionIdentifier
      }
    }()
    Task {
      await ComRaid.shared.handleNotificationOpen(data: data, actionId: actionId)
      completion(nil)
    }
  }

  private func attachReceiveListenersIfNeeded() {
    listenerLock.withLock {
      if foregroundToken == nil {
        foregroundToken = RemoteReceiveHub.shared.addForegroundMessageListener(isHandler: false) { [weak self] event in
          self?.emit("comraid_message", Self.remoteMessageDictionary(event))
        }
      }
      if backgroundToken == nil {
        backgroundToken = RemoteReceiveHub.shared.addBackgroundMessageListener { [weak self] event in
          self?.emit("comraid_background_message", Self.remoteMessageDictionary(event))
        }
      }
      if openedToken == nil {
        openedToken = RemoteReceiveHub.shared.addNotificationOpenedListener { [weak self] event in
          self?.emit("comraid_notification_opened", Self.remoteMessageDictionary(event))
        }
      }
      if tokenRefreshToken == nil {
        tokenRefreshToken = RemoteReceiveHub.shared.addTokenRefreshListener { [weak self] token in
          self?.emit("comraid_token_refresh", ["token": token])
        }
      }
    }
  }

  private func emit(_ name: String, _ payload: NSDictionary) {
    let emitter = listenerLock.withLock { eventEmitter }
    emitter?(name, payload)
  }

  private static func anyHashableDictionary(_ value: NSDictionary) -> [AnyHashable: Any] {
    var out: [AnyHashable: Any] = [:]
    for (key, obj) in value {
      guard let hashable = key as? AnyHashable else { continue }
      out[hashable] = obj
    }
    return out
  }

  private static func remoteMessageDictionary(_ event: RemoteMessageEvent) -> NSDictionary {
    let result = NSMutableDictionary()
    if let messageId = event.messageId { result["messageId"] = messageId }
    if let deliveryId = event.deliveryId { result["deliveryId"] = deliveryId }
    if let attributionToken = event.attributionToken { result["attributionToken"] = attributionToken }
    if let title = event.title { result["title"] = title }
    if let body = event.body { result["body"] = body }
    if let deepLink = event.deepLink { result["deepLink"] = deepLink }
    if let actionId = event.actionId { result["actionId"] = actionId }
    if let imageUrl = event.imageUrl { result["imageUrl"] = imageUrl }
    if let subtitle = event.subtitle { result["subtitle"] = subtitle }
    if let sound = event.sound { result["sound"] = sound }
    if let badge = event.badge { result["badge"] = badge }
    if let threadId = event.threadId { result["threadId"] = threadId }
    if let androidChannelId = event.androidChannelId {
      result["androidChannelId"] = androidChannelId
    }
    result["priority"] = event.priority
    if let countdownEndsAt = event.countdownEndsAt {
      result["countdownEndsAt"] = PushPayload.epochMillis(countdownEndsAt)
    }
    if let pinnedUntil = event.pinnedUntil {
      result["pinnedUntil"] = PushPayload.epochMillis(pinnedUntil)
    }
    result["data"] = event.data as NSDictionary
    if !event.actions.isEmpty {
      result["actions"] = event.actions.map { action -> NSDictionary in
        let obj = NSMutableDictionary()
        obj["id"] = action.id
        obj["text"] = action.text
        if let icon = action.icon { obj["icon"] = icon }
        return obj
      } as NSArray
    }
    return result
  }

  private static func parseRemoteMessage(_ messageJson: String) throws -> RemoteMessageEvent {
    guard let raw = messageJson.data(using: .utf8),
          let json = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
      throw NSError(
        domain: "ComRaid",
        code: 2001,
        userInfo: [NSLocalizedDescriptionKey: "presentNotification message must be a JSON object"]
      )
    }
    let dataObj = json["data"] as? [String: Any] ?? [:]
    var data: [String: String] = [:]
    for (key, value) in dataObj {
      if let string = value as? String {
        data[key] = string
      } else if let number = value as? NSNumber {
        data[key] = number.stringValue
      }
    }
    var actions: [RemoteMessageAction] = []
    if let actionsJson = json["actions"] as? [[String: Any]] {
      for obj in actionsJson {
        let id = (obj["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let text = (obj["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !id.isEmpty, !text.isEmpty else { continue }
        let icon = (obj["icon"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        actions.append(RemoteMessageAction(
          id: id,
          text: text,
          icon: (icon?.isEmpty == false) ? icon : nil
        ))
      }
    }
    func string(_ key: String) -> String? {
      (json[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
    func date(_ key: String) -> Date? {
      guard let millis = (json[key] as? NSNumber)?.doubleValue, millis > 0 else { return nil }
      return Date(timeIntervalSince1970: millis / 1_000)
    }
    return RemoteMessageEvent(
      messageId: string("messageId"),
      deliveryId: string("deliveryId"),
      attributionToken: string("attributionToken"),
      title: string("title"),
      body: string("body"),
      data: data,
      deepLink: string("deepLink"),
      actions: actions,
      actionId: string("actionId"),
      imageUrl: string("imageUrl"),
      subtitle: string("subtitle"),
      sound: string("sound"),
      badge: (json["badge"] as? NSNumber).map(\.intValue).flatMap { $0 >= 0 ? $0 : nil },
      threadId: string("threadId"),
      androidChannelId: string("androidChannelId"),
      priority: string("priority") ?? "high",
      countdownEndsAt: date("countdownEndsAt"),
      pinnedUntil: date("pinnedUntil")
    )
  }

  @objc public func setAPNsDeviceToken(
    _ tokenData: Data,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    Task {
      await ComRaid.shared.setAPNsDeviceToken(tokenData)
      completion(nil)
    }
  }

  @objc public func onPushTokenRefresh(
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    Task {
      do {
        try await ComRaid.shared.onPushTokenRefresh()
        completion(nil)
      } catch {
        completion(error as NSError)
      }
    }
  }

  @objc public func register(completion: @escaping @Sendable (NSError?) -> Void) {
    Task {
      do {
        try await ComRaid.shared.register()
        completion(nil)
      } catch let error as ComRaidError {
        completion(error.asNSError())
      } catch {
        completion(error as NSError)
      }
    }
  }

  @objc public func login(
    externalUserId: String,
    jwt: String?,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    Task {
      do {
        try await ComRaid.shared.login(
          externalUserId: externalUserId,
          jwt: jwt?.isEmpty == false ? jwt : nil
        )
        completion(nil)
      } catch {
        completion(error as NSError)
      }
    }
  }

  @objc public func logout(completion: @escaping @Sendable (NSError?) -> Void) {
    Task {
      do {
        try await ComRaid.shared.logout()
        completion(nil)
      } catch {
        completion(error as NSError)
      }
    }
  }

  @objc public func optOut(completion: @escaping @Sendable (NSError?) -> Void) {
    Task {
      do {
        try await ComRaid.shared.optOut()
        completion(nil)
      } catch {
        completion(error as NSError)
      }
    }
  }

  @objc public func optIn(completion: @escaping @Sendable (NSError?) -> Void) {
    Task {
      do {
        try await ComRaid.shared.optIn()
        completion(nil)
      } catch {
        completion(error as NSError)
      }
    }
  }

  // MARK: In-app messages

  @objc(addTriggerWithKey:value:completion:)
  public func addTrigger(key: String, value: String, completion: @escaping @Sendable (NSError?) -> Void) {
    Task {
      await ComRaid.shared.addTrigger(key: key, value: value)
      completion(nil)
    }
  }

  @objc(addTriggersWithJson:completion:)
  public func addTriggers(json: String, completion: @escaping @Sendable (NSError?) -> Void) {
    guard let data = json.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let triggers = object as? [String: String]
    else {
      completion(NSError(
        domain: "Comraid", code: 2002,
        userInfo: [NSLocalizedDescriptionKey: "Triggers must encode a JSON object of strings"]
      ))
      return
    }
    Task {
      await ComRaid.shared.addTriggers(triggers)
      completion(nil)
    }
  }

  @objc(removeTriggerWithKey:completion:)
  public func removeTrigger(key: String, completion: @escaping @Sendable (NSError?) -> Void) {
    Task {
      await ComRaid.shared.removeTrigger(key: key)
      completion(nil)
    }
  }

  @objc(clearTriggersWithCompletion:)
  public func clearTriggers(completion: @escaping @Sendable (NSError?) -> Void) {
    Task {
      await ComRaid.shared.clearTriggers()
      completion(nil)
    }
  }

  @objc(getTriggersWithCompletion:)
  public func getTriggers(completion: @escaping @Sendable (NSDictionary?, NSError?) -> Void) {
    Task {
      let triggers: [String: String] = await ComRaid.shared.getTriggers()
      completion(triggers as NSDictionary, nil)
    }
  }

  @objc(setInAppMessagesPaused:completion:)
  public func setInAppMessagesPaused(_ paused: Bool, completion: @escaping @Sendable (NSError?) -> Void) {
    Task {
      await ComRaid.shared.setInAppMessagesPaused(paused)
      completion(nil)
    }
  }

  @objc(isInAppMessagesPausedWithCompletion:)
  public func isInAppMessagesPaused(completion: @escaping @Sendable (Bool, NSError?) -> Void) {
    Task {
      completion(await ComRaid.shared.isInAppMessagesPaused(), nil)
    }
  }

  @objc(optOutInAppWithCompletion:)
  public func optOutInApp(completion: @escaping @Sendable (NSError?) -> Void) {
    Task {
      do {
        try await ComRaid.shared.optOutInApp()
        completion(nil)
      } catch {
        completion(error as NSError)
      }
    }
  }

  @objc(optInInAppWithCompletion:)
  public func optInInApp(completion: @escaping @Sendable (NSError?) -> Void) {
    Task {
      do {
        try await ComRaid.shared.optInInApp()
        completion(nil)
      } catch {
        completion(error as NSError)
      }
    }
  }

  /// When enabled the SDK draws nothing itself: each message is emitted as `comraid_in_app_present`
  /// and the host reports outcomes back by message id.
  @objc(setInAppMessagePresenterEnabled:completion:)
  public func setInAppMessagePresenterEnabled(_ enabled: Bool, completion: @escaping @Sendable (NSError?) -> Void) {
    Task {
      if enabled {
        await ComRaid.shared.setInAppMessagePresenter { [weak self] message, handle, triggers in
          self?.presentInApp(message, handle, triggers)
        }
      } else {
        await ComRaid.shared.setInAppMessagePresenter(nil)
        listenerLock.withLock { inAppHandles = [:] }
      }
      completion(nil)
    }
  }

  @objc(inAppImpressionWithMessageId:completion:)
  public func inAppImpression(messageId: String, completion: @escaping @Sendable (NSError?) -> Void) {
    reportInApp(messageId, forget: false, completion) { $0.impression() }
  }

  @objc(inAppClickedWithMessageId:buttonId:completion:)
  public func inAppClicked(messageId: String, buttonId: String, completion: @escaping @Sendable (NSError?) -> Void) {
    reportInApp(messageId, forget: false, completion) { $0.clicked(buttonId: buttonId) }
  }

  @objc(inAppDismissedWithMessageId:completion:)
  public func inAppDismissed(messageId: String, completion: @escaping @Sendable (NSError?) -> Void) {
    reportInApp(messageId, forget: true, completion) { $0.dismissed() }
  }

  /// Apply an outcome to the handle for `messageId`. An unknown id (already dismissed, or never
  /// presented) is a harmless no-op, not an error.
  private func reportInApp(
    _ messageId: String,
    forget: Bool,
    _ completion: @escaping @Sendable (NSError?) -> Void,
    _ apply: @escaping @Sendable (any InAppMessageHandle) -> Void
  ) {
    let handle = listenerLock.withLock { () -> (any InAppMessageHandle)? in
      let found = inAppHandles[messageId]
      if forget { inAppHandles[messageId] = nil }
      return found
    }
    guard let handle else {
      completion(nil)
      return
    }
    Task {
      apply(handle)
      await (handle as? InAppOutcomeHandle)?.settle()
      completion(nil)
    }
  }

  private func presentInApp(_ message: InAppMessage, _ handle: any InAppMessageHandle, _ triggers: [String: String]) {
    listenerLock.withLock { inAppHandles[message.id] = handle }
    emit("comraid_in_app_present", [
      "message": Self.inAppMessageDictionary(message),
      "triggers": triggers as NSDictionary,
    ])
  }

  private func attachInAppListenerIfNeeded() {
    let needsAttach = listenerLock.withLock { () -> Bool in
      guard inAppListenerToken == nil, inAppAttachTask == nil else { return false }
      return true
    }
    guard needsAttach else { return }
    let task = Task { [weak self] in
      guard let bridge = self else { return }
      let listener = BridgeInAppListener { [weak bridge] type, message, button in
        var payload: [String: Any] = ["type": type, "message": Self.inAppMessageDictionary(message)]
        if let button { payload["button"] = Self.inAppButtonDictionary(button) }
        bridge?.emit("comraid_in_app_lifecycle", payload as NSDictionary)
      }
      let token = await ComRaid.shared.addInAppMessageListener(listener)
      bridge.listenerLock.withLock { bridge.inAppListenerToken = token }
    }
    listenerLock.withLock { inAppAttachTask = task }
  }

  private static func inAppButtonDictionary(_ button: InAppButton) -> NSDictionary {
    var out: [String: Any] = ["id": button.id, "label": button.label]
    if let deepLink = button.deepLink { out["deepLink"] = deepLink }
    return out as NSDictionary
  }

  /// The wire shape the React Native layer parses. Window instants are epoch milliseconds.
  private static func inAppMessageDictionary(_ message: InAppMessage) -> NSDictionary {
    var out: [String: Any] = [
      "id": message.id,
      "layout": message.layout.rawValue,
      "title": message.title,
      "body": message.body,
      "buttons": message.buttons.map { inAppButtonDictionary($0) },
      "isTest": message.isTest,
    ]
    if let imageURL = message.imageURL { out["imageUrl"] = imageURL }
    if let startAt = message.startAt { out["startAt"] = startAt.timeIntervalSince1970 * 1000 }
    if let endAt = message.endAt { out["endAt"] = endAt.timeIntervalSince1970 * 1000 }
    return out as NSDictionary
  }

  @objc public func capabilities(
    completion: @escaping @Sendable (NSDictionary?, NSError?) -> Void
  ) {
    Task {
      let value = await ComRaid.shared.capabilities()
      completion([
        "platform": "ios",
        "notificationsEnabled": value.notificationsEnabled,
        "authorizationStatus": value.authorizationStatus.rawValue,
        "exactAlarmsAvailable": false,
        "liveActivitiesEnabled": value.liveActivitiesEnabled,
      ], nil)
    }
  }

  @available(iOSApplicationExtension, unavailable)
  @objc public func requestNotificationPermission(
    completion: @escaping @Sendable (Bool, NSError?) -> Void
  ) {
    requestNotificationPermission(options: ["alert", "badge", "sound"], completion: completion)
  }

  /**
   Requests notification permission with explicit options.
   Recognized option strings: `alert`, `badge`, `sound`, `provisional`, `carPlay`,
   `criticalAlert`, `providesAppNotificationSettings`, `announcement`.
   */
  @available(iOSApplicationExtension, unavailable)
  @objc public func requestNotificationPermission(
    options: [String],
    completion: @escaping @Sendable (Bool, NSError?) -> Void
  ) {
    let authorizationOptions = Self.authorizationOptions(options)
    Task {
      do {
        completion(try await ComRaid.shared.requestPermission(options: authorizationOptions), nil)
      } catch {
        completion(false, error as NSError)
      }
    }
  }

  @objc public func schedule(
    id: String,
    title: String,
    body: String,
    triggerAtMillis: Double,
    requestedPrecision: String,
    fallbackPolicy: String,
    userInfo: NSDictionary,
    completion: @escaping @Sendable (NSDictionary?, NSError?) -> Void
  ) {
    schedule(
      id: id,
      title: title,
      body: body,
      triggerAtMillis: triggerAtMillis,
      requestedPrecision: requestedPrecision,
      fallbackPolicy: fallbackPolicy,
      userInfo: userInfo,
      pinned: false,
      pinnedDurationMillis: 0,
      actions: nil,
      sound: nil,
      completion: completion
    )
  }

  /// `pinnedDurationMillis` 0 means the default (8 hours). iOS ignores pinning.
  @objc public func schedule(
    id: String,
    title: String,
    body: String,
    triggerAtMillis: Double,
    requestedPrecision: String,
    fallbackPolicy: String,
    userInfo: NSDictionary,
    pinned: Bool,
    pinnedDurationMillis: Double,
    completion: @escaping @Sendable (NSDictionary?, NSError?) -> Void
  ) {
    schedule(
      id: id,
      title: title,
      body: body,
      triggerAtMillis: triggerAtMillis,
      requestedPrecision: requestedPrecision,
      fallbackPolicy: fallbackPolicy,
      userInfo: userInfo,
      pinned: pinned,
      pinnedDurationMillis: pinnedDurationMillis,
      actions: nil,
      sound: nil,
      completion: completion
    )
  }

  /// Schedule with action buttons and an optional sound name. Blank/`nil` sound uses the SDK default.
  @objc public func schedule(
    id: String,
    title: String,
    body: String,
    triggerAtMillis: Double,
    requestedPrecision: String,
    fallbackPolicy: String,
    userInfo: NSDictionary,
    pinned: Bool,
    pinnedDurationMillis: Double,
    actions: NSArray?,
    sound: String?,
    completion: @escaping @Sendable (NSDictionary?, NSError?) -> Void
  ) {
    let safeUserInfo = stringDictionary(userInfo)
    let parsedActions: [ComRaidNotificationAction]
    do {
      parsedActions = try Self.notificationActions(actions)
    } catch {
      completion(nil, Self.localNotificationNSError(error))
      return
    }
    Task {
      do {
        let fallbackReason = try precisionFallback(
          requestedPrecision: requestedPrecision,
          fallbackPolicy: fallbackPolicy
        )
        let notification = ComRaidNotification(
          id: id,
          title: title,
          body: body,
          sound: sound,
          userInfo: safeUserInfo,
          actions: parsedActions,
          pinned: pinned,
          pinnedDuration: Self.pinnedDuration(millis: pinnedDurationMillis)
        )
        let date = Date(timeIntervalSince1970: triggerAtMillis / 1_000)
        try await ComRaid.shared.schedule(.init(notification: notification, triggerDate: date))
        let result = NSMutableDictionary(dictionary: [
          "id": id,
          "requestedPrecision": requestedPrecision,
          "appliedPrecision": "inexact",
          "triggerAtMillis": triggerAtMillis,
          "fallbackReason": fallbackReason,
        ])
        completion(result, nil)
      } catch {
        completion(nil, Self.localNotificationNSError(error))
      }
    }
  }

  /// Show a Local notification immediately. Action dictionaries use `id`, `text`, and optional `icon`.
  @objc public func presentLocalNotification(
    id: String,
    title: String,
    body: String,
    userInfo: NSDictionary,
    actions: NSArray?,
    sound: String?,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    let safeUserInfo = stringDictionary(userInfo)
    let parsedActions: [ComRaidNotificationAction]
    do {
      parsedActions = try Self.notificationActions(actions)
    } catch {
      completion(Self.localNotificationNSError(error))
      return
    }
    Task {
      do {
        try await ComRaid.shared.presentLocalNotification(
          ComRaidNotification(
            id: id,
            title: title,
            body: body,
            sound: sound,
            userInfo: safeUserInfo,
            actions: parsedActions
          )
        )
        completion(nil)
      } catch {
        completion(Self.localNotificationNSError(error))
      }
    }
  }

  @objc public func startTimer(
    id: String,
    title: String,
    body: String,
    durationMillis: Double,
    requestedPrecision: String,
    fallbackPolicy: String,
    userInfo: NSDictionary,
    completion: @escaping @Sendable (NSDictionary?, NSError?) -> Void
  ) {
    startTimer(
      id: id,
      title: title,
      body: body,
      durationMillis: durationMillis,
      requestedPrecision: requestedPrecision,
      fallbackPolicy: fallbackPolicy,
      userInfo: userInfo,
      showCountdown: false,
      pinned: false,
      pinnedDurationMillis: 0,
      completion: completion
    )
  }

  /// Same as the form with a countdown style, with the style `top`.
  @objc public func startTimer(
    id: String,
    title: String,
    body: String,
    durationMillis: Double,
    requestedPrecision: String,
    fallbackPolicy: String,
    userInfo: NSDictionary,
    showCountdown: Bool,
    pinned: Bool,
    pinnedDurationMillis: Double,
    completion: @escaping @Sendable (NSDictionary?, NSError?) -> Void
  ) {
    startTimer(
      id: id,
      title: title,
      body: body,
      durationMillis: durationMillis,
      requestedPrecision: requestedPrecision,
      fallbackPolicy: fallbackPolicy,
      userInfo: userInfo,
      showCountdown: showCountdown,
      countdownStyle: ComRaidCountdownStyle.top.rawValue,
      pinned: pinned,
      pinnedDurationMillis: pinnedDurationMillis,
      completion: completion
    )
  }

  /// `countdownStyle` is `top` or `rightSide`. `pinned` is accepted and ignored by iOS.
  @objc public func startTimer(
    id: String,
    title: String,
    body: String,
    durationMillis: Double,
    requestedPrecision: String,
    fallbackPolicy: String,
    userInfo: NSDictionary,
    showCountdown: Bool,
    countdownStyle: String,
    pinned: Bool,
    pinnedDurationMillis: Double,
    completion: @escaping @Sendable (NSDictionary?, NSError?) -> Void
  ) {
    let safeUserInfo = stringDictionary(userInfo)
    Task {
      do {
        guard let style = ComRaidCountdownStyle(rawValue: countdownStyle) else {
          throw NSError(
            domain: "ComRaid",
            code: 1004,
            userInfo: [NSLocalizedDescriptionKey: "Unsupported countdown style '\(countdownStyle)'"]
          )
        }
        let fallbackReason = try precisionFallback(
          requestedPrecision: requestedPrecision,
          fallbackPolicy: fallbackPolicy
        )
        let timer = try await ComRaid.shared.startTimer(
          id: id,
          duration: durationMillis / 1_000,
          notification: ComRaidNotification(
            id: id,
            title: title,
            body: body,
            userInfo: safeUserInfo,
            pinned: pinned,
            pinnedDuration: Self.pinnedDuration(millis: pinnedDurationMillis)
          ),
          showCountdown: showCountdown,
          countdownStyle: style
        )
        completion([
          "id": id,
          "requestedPrecision": requestedPrecision,
          "appliedPrecision": "inexact",
          "triggerAtMillis": (timer.targetDate?.timeIntervalSince1970 ?? 0) * 1_000,
          "fallbackReason": fallbackReason,
        ], nil)
      } catch {
        completion(nil, error as NSError)
      }
    }
  }

  @objc public func pauseTimer(
    id: String,
    completion: @escaping @Sendable (NSDictionary?, NSError?) -> Void
  ) {
    Task {
      do {
        completion(Self.timerDictionary(try await ComRaid.shared.pauseTimer(id: id)), nil)
      } catch {
        completion(nil, error as NSError)
      }
    }
  }

  @objc public func resumeTimer(
    id: String,
    completion: @escaping @Sendable (NSDictionary?, NSError?) -> Void
  ) {
    Task {
      do {
        completion(Self.timerDictionary(try await ComRaid.shared.resumeTimer(id: id)), nil)
      } catch {
        completion(nil, error as NSError)
      }
    }
  }

  @objc public func cancelTimer(
    id: String,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    Task {
      do {
        try await ComRaid.shared.cancelTimer(id: id)
        completion(nil)
      } catch {
        completion(error as NSError)
      }
    }
  }

  @objc public func timers(
    completion: @escaping @Sendable (NSArray?, NSError?) -> Void
  ) {
    Task {
      do {
        let values = try await ComRaid.shared.timers().map(Self.timerDictionary)
        completion(values as NSArray, nil)
      } catch {
        completion(nil, error as NSError)
      }
    }
  }

  @objc public func cancel(
    id: String,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    Task {
      do {
        try await ComRaid.shared.cancel(id: id)
        completion(nil)
      } catch {
        completion(error as NSError)
      }
    }
  }

  /// Remove a shown push; `id` is the receive event's `deliveryId`.
  @objc public func removeNotification(
    id: String,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    Task {
      await ComRaid.shared.removeNotification(id: id)
      completion(nil)
    }
  }

  @objc public func pendingSchedules(
    completion: @escaping @Sendable (NSArray?, NSError?) -> Void
  ) {
    Task {
      do {
        let schedules = try await ComRaid.shared.pendingSchedules().map { request in
          [
            "id": request.notification.id,
            "title": request.notification.title,
            "body": request.notification.body,
            "triggerAtMillis": request.triggerDate.timeIntervalSince1970 * 1_000,
          ] as NSDictionary
        }
        completion(schedules as NSArray, nil)
      } catch {
        completion(nil, error as NSError)
      }
    }
  }

  @objc public func setDeviceProperties(
    appVersion: String?,
    model: String?,
    osVersion: String?,
    extras: NSDictionary?,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    let properties = DeviceProperties(
      appVersion: appVersion?.nilIfEmpty,
      model: model?.nilIfEmpty,
      osVersion: osVersion?.nilIfEmpty,
      extras: stringExtras(extras)
    )
    Task {
      await ComRaid.shared.setDeviceProperties(properties)
      completion(nil)
    }
  }

  @objc public func setAttributes(
    _ attributes: NSDictionary,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    guard JSONSerialization.isValidJSONObject(attributes) else {
      completion(NSError(
        domain: "ComRaid",
        code: 2001,
        userInfo: [NSLocalizedDescriptionKey: "attributes must encode a JSON object"]
      ))
      return
    }
    let data: Data
    do {
      data = try JSONSerialization.data(withJSONObject: attributes)
    } catch {
      completion(error as NSError)
      return
    }
    Task {
      do {
        let object = try JSONSerialization.jsonObject(with: data)
        guard let map = object as? [String: Any] else {
          throw NSError(
            domain: "ComRaid",
            code: 2001,
            userInfo: [NSLocalizedDescriptionKey: "attributes must encode a JSON object"]
          )
        }
        try await ComRaid.shared.setAttributes(map)
        completion(nil)
      } catch {
        completion(error as NSError)
      }
    }
  }

  @objc public func acknowledgeDelivered(
    deliveryId: String,
    attributionToken: String,
    completion: @escaping @Sendable (Bool, NSError?) -> Void
  ) {
    Task {
      let ok = await ComRaid.shared.acknowledgeDelivered(
        deliveryId: deliveryId,
        attributionToken: attributionToken
      )
      completion(ok, nil)
    }
  }

  @objc public func acknowledgeOpened(
    deliveryId: String,
    attributionToken: String,
    actionId: String?,
    completion: @escaping @Sendable (Bool, NSError?) -> Void
  ) {
    let action = actionId.flatMap { $0.isEmpty ? nil : $0 }
    Task {
      let ok = await ComRaid.shared.acknowledgeOpened(
        deliveryId: deliveryId,
        attributionToken: attributionToken,
        actionId: action
      )
      completion(ok, nil)
    }
  }

  /// Live activities the SDK is tracking, as `[{id, type}]` (React Native `listActivities`).
  @objc public func listActivities(
    completion: @escaping @Sendable (NSArray?, NSError?) -> Void
  ) {
    Task {
      let items = await ComRaid.shared.trackedActivities().map {
        ["id": $0.id, "type": $0.type] as NSDictionary
      }
      completion(items as NSArray, nil)
    }
  }

  /// End a tracked Live activity (React Native `endActivity`). False for an unknown id.
  @objc public func endActivity(
    id: String,
    completion: @escaping @Sendable (Bool, NSError?) -> Void
  ) {
    Task {
      completion(await ComRaid.shared.endActivity(id: id), nil)
    }
  }

  /// Start a generic Live activity (React Native `startActivity`). `staleDateMillis` is 0 for none.
  /// Resolves `{id, type}`; the error says what to fix (see `ComRaidActivityError`).
  @objc public func startActivity(
    id: String,
    type: String,
    attributes: NSDictionary,
    content: NSDictionary,
    staleDateMillis: Double,
    completion: @escaping @Sendable (NSDictionary?, NSError?) -> Void
  ) {
    // Convert before the Task: NSDictionary is not Sendable.
    let parsed: (ComRaidJSONObject, ComRaidJSONObject)
    do {
      parsed = (try ComRaidJSONObject(jsonObject: attributes), try ComRaidJSONObject(jsonObject: content))
    } catch {
      completion(nil, Self.activityNSError(error))
      return
    }
    let staleDate = staleDateMillis > 0 ? Date(timeIntervalSince1970: staleDateMillis / 1000) : nil
    Task {
      do {
        let started = try await ComRaid.shared.startActivity(
          id: id, type: type, attributes: parsed.0, content: parsed.1, staleDate: staleDate)
        completion(["id": started.id, "type": started.type] as NSDictionary, nil)
      } catch {
        completion(nil, Self.activityNSError(error))
      }
    }
  }

  /// Change a running generic Live activity from the app (React Native `updateActivity`).
  @objc public func updateActivity(
    id: String,
    content: NSDictionary,
    staleDateMillis: Double,
    completion: @escaping @Sendable (NSError?) -> Void
  ) {
    let parsed: ComRaidJSONObject
    do {
      parsed = try ComRaidJSONObject(jsonObject: content)
    } catch {
      completion(Self.activityNSError(error))
      return
    }
    let staleDate = staleDateMillis > 0 ? Date(timeIntervalSince1970: staleDateMillis / 1000) : nil
    Task {
      do {
        try await ComRaid.shared.updateActivity(id: id, content: parsed, staleDate: staleDate)
        completion(nil)
      } catch {
        completion(Self.activityNSError(error))
      }
    }
  }

  /// An activity error as an `NSError`. React Native rejects with the domain as the error code, so
  /// each case has its own domain and JavaScript can tell them apart.
  private static func activityNSError(_ error: Error) -> NSError {
    guard let activityError = error as? ComRaidActivityError else { return error as NSError }
    let code: String = switch activityError {
    case .unsupported: "ACTIVITIES_UNSUPPORTED"
    case .disabled: "ACTIVITIES_DISABLED"
    case .invalidActivityId: "INVALID_ACTIVITY_ID"
    case .invalidActivityType: "INVALID_ACTIVITY_TYPE"
    case .tooLarge: "ACTIVITY_TOO_LARGE"
    case .invalidData: "INVALID_ACTIVITY_DATA"
    case .notRunning: "ACTIVITY_NOT_RUNNING"
    case .startFailed: "ACTIVITY_START_FAILED"
    }
    return NSError(
      domain: code, code: 0,
      userInfo: [NSLocalizedDescriptionKey: activityError.errorDescription ?? "Live activity error"])
  }

  @objc public func flushAcks(completion: @escaping @Sendable (NSError?) -> Void) {
    Task {
      await ComRaid.shared.flushAcks()
      completion(nil)
    }
  }

  private func stringDictionary(_ value: NSDictionary) -> [String: String] {
    value.reduce(into: [:]) { result, entry in
      guard let key = entry.key as? String, let string = entry.value as? String else { return }
      result[key] = string
    }
  }

  private func stringExtras(_ value: NSDictionary?) -> [String: String] {
    guard let value else { return [:] }
    return value.reduce(into: [:]) { result, entry in
      guard let key = entry.key as? String else { return }
      switch entry.value {
      case is NSNull:
        break
      case let string as String:
        result[key] = string
      case let number as NSNumber:
        result[key] = number.stringValue
      default:
        result[key] = "\(entry.value)"
      }
    }
  }

}

private extension String {
  var nilIfEmpty: String? {
    let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}

extension ComRaidObjCBridge {
  private static func timerDictionary(_ timer: ComRaidTimer) -> NSDictionary {
    [
      "id": timer.id,
      "title": timer.notification.title,
      "body": timer.notification.body,
      "state": timer.state.rawValue,
      "triggerAtMillis": (timer.targetDate?.timeIntervalSince1970 ?? 0) * 1_000,
      "remainingDurationMs": timer.remainingDuration * 1_000,
    ] as NSDictionary
  }

  private static func pinnedDuration(millis: Double) -> TimeInterval {
    millis == 0 ? ComRaidNotification.defaultPinnedDuration : millis / 1_000
  }

  private static func notificationActions(_ value: NSArray?) throws -> [ComRaidNotificationAction] {
    guard let value else { return [] }
    return try value.map { item in
      guard let obj = item as? NSDictionary else {
        throw ComRaidError.invalidConfiguration("Local notification actions must be objects with id and text")
      }
      let id = (obj["id"] as? String) ?? ""
      let text = (obj["text"] as? String) ?? ""
      let icon = (obj["icon"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      return ComRaidNotificationAction(
        id: id,
        text: text,
        icon: (icon?.isEmpty == false) ? icon : nil
      )
    }
  }

  /// Keep validation messages on Local notification bridge errors. `ComRaidError` is not
  /// `LocalizedError`, so `error as NSError` would otherwise drop the Swift message.
  private static func localNotificationNSError(_ error: Error) -> NSError {
    if let comraid = error as? ComRaidError {
      return comraid.asNSError()
    }
    return error as NSError
  }

  private static func authorizationOptions(_ names: [String]) -> UNAuthorizationOptions {
    var options: UNAuthorizationOptions = []
    for name in names {
      switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
      case "alert": options.insert(.alert)
      case "badge": options.insert(.badge)
      case "sound": options.insert(.sound)
      case "provisional": options.insert(.provisional)
      case "carplay": options.insert(.carPlay)
      case "criticalalert": options.insert(.criticalAlert)
      case "providesappnotificationsettings": options.insert(.providesAppNotificationSettings)
      case "announcement":
        if #available(iOS 15.0, *) {
          options.insert(.announcement)
        }
      default:
        break
      }
    }
    return options.isEmpty ? [.alert, .badge, .sound] : options
  }

  private func precisionFallback(
    requestedPrecision: String,
    fallbackPolicy: String
  ) throws -> String {
    guard requestedPrecision == "inexact" || requestedPrecision == "exact" else {
      throw NSError(
        domain: "ComRaid",
        code: 1001,
        userInfo: [NSLocalizedDescriptionKey: "Unsupported precision '\(requestedPrecision)'"]
      )
    }
    guard fallbackPolicy == "fail" || fallbackPolicy == "useInexact" else {
      throw NSError(
        domain: "ComRaid",
        code: 1002,
        userInfo: [NSLocalizedDescriptionKey: "Unsupported fallback policy '\(fallbackPolicy)'"]
      )
    }
    if requestedPrecision == "exact" {
      guard fallbackPolicy == "useInexact" else {
        throw NSError(
          domain: "ComRaid",
          code: 1003,
          userInfo: [NSLocalizedDescriptionKey: "Exact alarm semantics are unavailable in this iOS notification API"]
        )
      }
      return "Exact alarm semantics are unavailable on iOS; scheduled as a notification"
    }
    return ""
  }
}

/// Forwards In-app message lifecycle steps to the bridge's event emitter.
private final class BridgeInAppListener: InAppMessageListener, @unchecked Sendable {
  private let forward: @Sendable (String, InAppMessage, InAppButton?) -> Void

  init(_ forward: @escaping @Sendable (String, InAppMessage, InAppButton?) -> Void) {
    self.forward = forward
  }

  func willDisplay(_ message: InAppMessage) { forward("willDisplay", message, nil) }
  func didDisplay(_ message: InAppMessage) { forward("didDisplay", message, nil) }
  func willDismiss(_ message: InAppMessage) { forward("willDismiss", message, nil) }
  func didDismiss(_ message: InAppMessage) { forward("didDismiss", message, nil) }
  func didClick(_ message: InAppMessage, button: InAppButton) { forward("didClick", message, button) }
}
