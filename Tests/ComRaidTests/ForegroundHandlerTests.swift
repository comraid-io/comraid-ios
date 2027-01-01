import Foundation
import Testing
import UserNotifications
@testable import ComRaid

/// Seam: the two calls a host makes from `willPresent`, `handleRemoteNotification` then `presentationOptions`.
@Suite struct ForegroundHandlerTests {
  @Test func withoutAHandlerAPushShowsUnlessTheSettingIsFalse() async throws {
    #expect(try await Phone(setting: nil).push() == true)
    #expect(try await Phone(setting: true).push() == true)
    #expect(try await Phone(setting: false).push() == false)
  }

  @Test(arguments: [(nil, false), (true, true), (false, false)] as [(Bool?, Bool)])
  func withAHandlerAPushShowsOnlyWhenTheSettingIsTrue(setting: Bool?, shows: Bool) async throws {
    let phone = try await Phone(setting: setting)
    _ = await phone.addHandler()
    #expect(await phone.push() == shows)
    #expect(phone.handled.count == 1)
    #expect(await phone.deliveredReports() == 1)
  }

  @Test(arguments: [nil, true, false] as [Bool?])
  func presentingFromTheHandlerLeavesOneNotificationAndRunsItOnce(setting: Bool?) async throws {
    let phone = try await Phone(setting: setting)
    _ = await phone.addHandler()
    await phone.push()
    // The handler's own work runs after the system was given its answer, so the original may be up.
    try await phone.present()
    try await phone.present()
    #expect(await phone.shown() == ["comraid.present.d1"])
    #expect(phone.handled.count == 1)
    #expect(await phone.deliveredReports() == 1)
  }

  @Test func presentingBeforeTheSystemAsksHidesTheOriginal() async throws {
    let phone = try await Phone(setting: true)
    _ = await phone.addHandler()
    await phone.comraid.handleRemoteNotification(userInfo: Phone.alert, appInForeground: true)
    try await phone.present()
    #expect(await phone.comraid.presentationOptions(for: Phone.alert).isEmpty)
    // The same Delivery arriving again starts over.
    #expect(await phone.push() == true)
  }

  @Test func theOriginalIsRemovedEvenIfItShowsUpLate() async throws {
    let phone = try await Phone(setting: true)
    _ = await phone.addHandler()
    await phone.comraid.handleRemoteNotification(userInfo: Phone.alert, appInForeground: true)
    #expect(await !phone.comraid.presentationOptions(for: Phone.alert).isEmpty)
    try await phone.present()
    phone.center.add("apns-uuid", deliveryId: "d1")
    for _ in 0..<100 where await phone.shown().count > 1 { try await Task.sleep(nanoseconds: 50_000_000) }
    #expect(await phone.shown() == ["comraid.present.d1"])
  }

  @Test func aFailedPresentDoesNotHideTheOriginal() async throws {
    let phone = try await Phone(setting: true, presentFails: true)
    await phone.comraid.handleRemoteNotification(userInfo: Phone.alert, appInForeground: true)
    await #expect(throws: (any Error).self) { try await phone.present() }
    #expect(await !phone.comraid.presentationOptions(for: Phone.alert).isEmpty)
  }

  @Test func aDataOnlyPushNeverShowsByItselfButCanBePresented() async throws {
    let phone = try await Phone(setting: true)
    _ = await phone.addHandler()
    #expect(await phone.push(Phone.alert.merging(["cr_data_only": "true"]) { $1 }) == false)
    #expect(phone.handled.count == 1)
    try await phone.present()
    #expect(await phone.shown() == ["comraid.present.d1"])
  }

  @Test func aLocalNotificationAlwaysShowsAndNeverRunsTheHandler() async throws {
    let phone = try await Phone(setting: false)
    _ = await phone.addHandler()
    try await phone.comraid.presentLocalNotification(
      .init(id: "l1", title: "Quiz", body: "Ready", userInfo: ["cr_sdk_created": "no", "route": "quiz"])
    )
    try await phone.comraid.startTimer(
      id: "t1", duration: 60, notification: .init(id: "t1", title: "Timer", body: "Done")
    )
    let contents = phone.scheduler.presented.map(\.userInfo) + phone.scheduler.scheduled.map(\.notification.userInfo)
    #expect(contents.count == 2)
    for userInfo in contents {
      #expect(await phone.push(userInfo) == true)
      await phone.comraid.handleNotificationOpen(userInfo: userInfo)
    }
    #expect(phone.handled.isEmpty)
    #expect(phone.opened.count == 2)
    #expect(phone.opened.first?.data == ["route": "quiz"], "the marker is not developer data")
  }

  @Test func aDeveloperCannotMarkAPushAsCreatedByTheSDK() {
    let event = RemoteMessageMapper.toEvent(["cr_title": "Hi", "cr_sdk_created": "true", "a": "b"])
    #expect(event.data == ["a": "b"])
    #expect(RemoteMessageMapper.toPayload(event)["cr_sdk_created"] == nil)
  }

  @Test func removingTheLastHandlerBringsAutomaticDisplayBack() async throws {
    let phone = try await Phone(setting: nil)
    let first = await phone.addHandler()
    let second = await phone.addHandler()
    await phone.comraid.removeForegroundMessageListener(second)
    #expect(await phone.push() == false)
    await phone.comraid.removeForegroundMessageListener(first)
    #expect(await phone.push() == true)
  }

  @Test func theHandlersAtArrivalDecide() async throws {
    let phone = try await Phone(setting: nil)
    let handler = await phone.addHandler()
    await phone.comraid.handleRemoteNotification(userInfo: Phone.alert, appInForeground: true)
    await phone.comraid.removeForegroundMessageListener(handler)
    #expect(await phone.comraid.presentationOptions(for: Phone.alert).isEmpty)
  }

  @Test func aWrapperListenerOnlyCountsOnceItsDeveloperHasAHandler() async throws {
    let phone = try await Phone(setting: nil)
    _ = phone.hub.addForegroundMessageListener(isHandler: false) { phone.record($0) }
    #expect(await phone.push() == true)
    phone.hub.setWrapperHandlerRegistered(true)
    #expect(await phone.push() == false)
    phone.hub.setWrapperHandlerRegistered(false)
    #expect(await phone.push() == true)
    #expect(phone.handled.count == 3)
  }

  @Test(arguments: [nil, true, false] as [Bool?])
  func theSavedSettingKeepsNotSetApart(setting: Bool?) {
    let store = SdkConfigStore(suiteName: "comraid.foreground.\(UUID().uuidString)")
    store.save(.init(appId: "cr_app_test", apnsEnvironment: .sandbox, displayForegroundNotifications: true))
    store.save(.init(appId: "cr_app_test", apnsEnvironment: .sandbox, displayForegroundNotifications: setting))
    #expect(store.load()?.displayForegroundNotifications == setting)
  }
}

/// A phone with the app open: what the SDK tells the system to show ends up in `center`.
private final class Phone: @unchecked Sendable {
  static let alert: [String: String] = [
    "cr_delivery_id": "d1", "cr_attribution_token": "tok", "cr_title": "Hello", "cr_body": "World",
  ]

  let hub = RemoteReceiveHub()
  let comraid: ComRaid
  let scheduler = RecordingLocalNotificationScheduler()
  let center = ShownCenter()
  private let acks = CountingTransport()
  private let lock = NSLock()
  private(set) var handled: [RemoteMessageEvent] = []
  private(set) var opened: [RemoteMessageEvent] = []

  init(setting: Bool?, presentFails: Bool = false) async throws {
    comraid = ComRaid(receiveHub: hub)
    let center = center
    try await comraid.configureForTests(
      .init(
        appId: "cr_app_test",
        apnsEnvironment: .sandbox,
        storageSuiteName: "comraid.foreground.\(UUID().uuidString)",
        displayForegroundNotifications: setting
      ),
      transport: acks,
      tokenProvider: Token(),
      subscriptionStore: InMemorySubscriptionStore(),
      localNotificationScheduler: scheduler,
      deliveredNotificationCenter: center,
      presentRemote: { data in
        if presentFails { throw ComRaidError.persistenceFailed }
        let id = data["cr_delivery_id"] ?? ""
        center.add(RemoteNotificationDisplay.presentedIdentifier(deliveryId: id), deliveryId: id)
      }
    )
    _ = await comraid.addNotificationOpenedListener { [weak self] event in
      self?.lock.withLock { self?.opened.append(event) }
    }
  }

  func record(_ event: RemoteMessageEvent) {
    lock.withLock { handled.append(event) }
  }

  func addHandler() async -> ComRaidListenerToken {
    await comraid.addForegroundMessageListener { [weak self] in self?.record($0) }
  }

  /// What a host does in `willPresent`. Returns whether the system shows the Notification.
  @discardableResult
  func push(_ userInfo: [String: String] = alert) async -> Bool {
    await comraid.handleRemoteNotification(userInfo: userInfo, appInForeground: true)
    let shows = await !comraid.presentationOptions(for: userInfo).isEmpty
    if shows { center.add("apns-uuid", deliveryId: userInfo["cr_delivery_id"] ?? "") }
    return shows
  }

  /// Presents and then lets the copy come back through the delegate, as iOS does.
  func present() async throws {
    try await comraid.presentNotification(data: Self.alert)
    let copy = PushPayload.fromUserInfo(RemoteNotificationDisplay.content(from: Self.alert).userInfo)
    await comraid.handleRemoteNotification(userInfo: copy, appInForeground: true)
    #expect(await !comraid.presentationOptions(for: copy).isEmpty)
  }

  func shown() async -> [String] { await center.identifiers(deliveryId: "d1") }

  func deliveredReports() async -> Int {
    acks.paths.filter { $0.hasSuffix("/d1/delivered") }.count
  }
}

private final class ShownCenter: DeliveredNotificationCenter, @unchecked Sendable {
  private let lock = NSLock()
  private var shown: [String: String] = [:]

  func add(_ identifier: String, deliveryId: String) {
    lock.withLock { shown[identifier] = deliveryId }
  }

  func identifiers(deliveryId: String) async -> [String] {
    lock.withLock { shown.filter { $0.value == deliveryId }.map(\.key).sorted() }
  }

  func remove(identifiers: [String]) {
    lock.withLock { for identifier in identifiers { shown[identifier] = nil } }
  }
}

private final class CountingTransport: HttpTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var sent: [String] = []
  var paths: [String] { lock.withLock { sent } }

  func execute(_ request: HttpRequest) async throws -> HttpResponse {
    lock.withLock { sent.append(request.path) }
    return HttpResponse(statusCode: 200, body: Data("{}".utf8))
  }
}

private struct Token: TokenProvider {
  func currentToken() async throws -> String { "token" }
}
