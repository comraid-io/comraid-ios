import Foundation
import Testing
@testable import ComRaid

@Suite(.serialized)
struct ComRaidLocalNotificationTests {
  @Test func schedulePersistsAndArmsSystemRequest() async throws {
    let harness = try await ScheduleHarness.make()
    let trigger = harness.clock.now.addingTimeInterval(30)

    try await harness.comraid.schedule(
      .init(
        notification: .init(id: "local-1", title: "Ping", body: "Soon"),
        triggerDate: trigger
      )
    )

    #expect(harness.scheduler.scheduled.map(\.notification.id) == ["local-1"])
    let pending = try await harness.comraid.pendingSchedules()
    #expect(pending.map(\.notification.id) == ["local-1"])
  }

  @Test func cancelRemovesFromStoreAndScheduler() async throws {
    let harness = try await ScheduleHarness.make()
    try await harness.comraid.schedule(
      .init(
        notification: .init(id: "local-1", title: "Ping", body: "Soon"),
        triggerDate: harness.clock.now.addingTimeInterval(30)
      )
    )

    try await harness.comraid.cancel(id: "local-1")

    #expect(try await harness.comraid.pendingSchedules().isEmpty)
    #expect(harness.scheduler.cancelled == ["local-1"])
    #expect(harness.scheduler.removedDelivered == ["local-1"])
  }

  @Test func pendingSchedulesListsActiveRequests() async throws {
    let harness = try await ScheduleHarness.make()
    try await harness.comraid.schedule(
      .init(
        notification: .init(id: "a", title: "A", body: "1"),
        triggerDate: harness.clock.now.addingTimeInterval(10)
      )
    )
    try await harness.comraid.schedule(
      .init(
        notification: .init(id: "b", title: "B", body: "2"),
        triggerDate: harness.clock.now.addingTimeInterval(20)
      )
    )

    let ids = Set(try await harness.comraid.pendingSchedules().map(\.notification.id))
    #expect(ids == Set(["a", "b"]))
  }

  @Test func schedulePastTriggerThrows() async throws {
    let harness = try await ScheduleHarness.make()

    await #expect(throws: ComRaidError.triggerMustBeInFuture) {
      try await harness.comraid.schedule(
        .init(
          notification: .init(id: "past", title: "Too late", body: "Nope"),
          triggerDate: harness.clock.now
        )
      )
    }
    #expect(harness.scheduler.scheduled.isEmpty)
    #expect(try await harness.comraid.pendingSchedules().isEmpty)
  }

  @Test func presentLocalNotificationArmsImmediateRequest() async throws {
    let harness = try await ScheduleHarness.make()

    try await harness.comraid.presentLocalNotification(
      .init(id: "local-1", title: "Play now", body: "Your quiz is ready")
    )

    #expect(harness.scheduler.presented.map(\.id) == ["local-1"])
    #expect(harness.scheduler.presentedImmediate == [true])
    #expect(harness.scheduler.scheduled.isEmpty)
    #expect(try await harness.comraid.pendingSchedules().isEmpty)
  }

  @Test func presentLocalNotificationRegistersMatchingActionCategory() async throws {
    let harness = try await ScheduleHarness.make()
    let actions = [ComRaidNotificationAction(id: "START_QUIZ", text: "Start Quiz")]

    try await harness.comraid.presentLocalNotification(
      .init(id: "quiz-1", title: "Play now", body: "Your quiz is ready", actions: actions)
    )

    let presented = try #require(harness.scheduler.presented.first)
    #expect(presented.actions.map(\.id) == ["START_QUIZ"])
    let expected = RemoteNotificationDisplay.categories(from: [
      "cr_actions": #"[{"id":"START_QUIZ","text":"Start Quiz"}]"#,
    ])[0]
    #expect(presented.categoryIdentifier == expected.identifier)
    #expect(expected.actions.map(\.identifier) == ["START_QUIZ"])
    #expect(expected.actions.map(\.title) == ["Start Quiz"])
    #expect(harness.scheduler.registeredActionIds == [["START_QUIZ"]])
  }

  @Test func presentLocalNotificationDefaultsOmittedSound() async throws {
    let harness = try await ScheduleHarness.make()
    var notification = ComRaidNotification(id: "sound-1", title: "Ping", body: "Now")
    notification.sound = nil

    try await harness.comraid.presentLocalNotification(notification)

    #expect(harness.scheduler.presented.first?.sound == "default")
  }

  @Test func scheduleRegistersActionCategoryAndPersistsActions() async throws {
    let harness = try await ScheduleHarness.make()
    let actions = [ComRaidNotificationAction(id: "START_QUIZ", text: "Start Quiz", icon: "play")]

    try await harness.comraid.schedule(
      .init(
        notification: .init(
          id: "quiz-later",
          title: "Play later",
          body: "Quiz soon",
          actions: actions
        ),
        triggerDate: harness.clock.now.addingTimeInterval(30)
      )
    )

    let scheduled = try #require(harness.scheduler.scheduled.first)
    #expect(scheduled.notification.actions.map(\.id) == ["START_QUIZ"])
    #expect(scheduled.notification.sound == "default")
    let expected = RemoteNotificationDisplay.categories(from: [
      "cr_actions": #"[{"id":"START_QUIZ","text":"Start Quiz","icon":"play"}]"#,
    ])[0]
    #expect(scheduled.notification.categoryIdentifier == expected.identifier)
    #expect(harness.scheduler.registeredActionIds == [["START_QUIZ"]])
    #expect(try await harness.comraid.pendingSchedules().first?.notification.actions == actions)
  }

  @Test func presentLocalNotificationRejectsBlankTitle() async throws {
    let harness = try await ScheduleHarness.make()

    await #expect(throws: ComRaidError.self) {
      try await harness.comraid.presentLocalNotification(
        .init(id: "blank-title", title: "  ", body: "Body")
      )
    }
    #expect(harness.scheduler.presented.isEmpty)
  }

  @Test func presentAndScheduleRejectInvalidLocalNotifications() async throws {
    let harness = try await ScheduleHarness.make()
    let future = harness.clock.now.addingTimeInterval(30)

    await #expect(throws: ComRaidError.invalidIdentifier) {
      try await harness.comraid.presentLocalNotification(.init(id: " ", title: "T", body: "B"))
    }
    await #expect(throws: ComRaidError.invalidConfiguration("Local notification body is required")) {
      try await harness.comraid.presentLocalNotification(.init(id: "id", title: "T", body: ""))
    }
    await #expect(throws: ComRaidError.invalidConfiguration("Local notification actions must contain at most 3 items")) {
      try await harness.comraid.presentLocalNotification(
        .init(
          id: "too-many",
          title: "T",
          body: "B",
          actions: [
            .init(id: "a", text: "A"),
            .init(id: "b", text: "B"),
            .init(id: "c", text: "C"),
            .init(id: "d", text: "D"),
          ]
        )
      )
    }
    await #expect(throws: ComRaidError.invalidConfiguration("Local notification action id is required")) {
      try await harness.comraid.presentLocalNotification(
        .init(id: "blank-action", title: "T", body: "B", actions: [.init(id: " ", text: "Go")])
      )
    }
    await #expect(throws: ComRaidError.invalidConfiguration("Local notification action text is required")) {
      try await harness.comraid.schedule(
        .init(
          notification: .init(id: "blank-text", title: "T", body: "B", actions: [.init(id: "go", text: "")]),
          triggerDate: future
        )
      )
    }
    await #expect(throws: ComRaidError.invalidConfiguration("Local notification action ids must be unique")) {
      try await harness.comraid.schedule(
        .init(
          notification: .init(
            id: "dup",
            title: "T",
            body: "B",
            actions: [.init(id: "go", text: "Go"), .init(id: "go", text: "Again")]
          ),
          triggerDate: future
        )
      )
    }

    #expect(harness.scheduler.presented.isEmpty)
    #expect(harness.scheduler.scheduled.isEmpty)
  }

  @Test func presentLocalNotificationReplacesExistingId() async throws {
    let harness = try await ScheduleHarness.make()
    try await harness.comraid.presentLocalNotification(
      .init(id: "same", title: "First", body: "One")
    )
    try await harness.comraid.presentLocalNotification(
      .init(id: "same", title: "Second", body: "Two")
    )

    #expect(harness.scheduler.presented.map(\.title) == ["Second"])
  }

  @Test func presentLocalNotificationReplacesPendingScheduleWithSameId() async throws {
    let harness = try await ScheduleHarness.make()
    try await harness.comraid.schedule(
      .init(
        notification: .init(id: "same", title: "Later", body: "Soon"),
        triggerDate: harness.clock.now.addingTimeInterval(30)
      )
    )

    try await harness.comraid.presentLocalNotification(
      .init(id: "same", title: "Now", body: "Ready")
    )

    #expect(try await harness.comraid.pendingSchedules().isEmpty)
    #expect(harness.scheduler.presented.map(\.title) == ["Now"])
  }

  @Test func cancelRemovesPresentedPendingAndDelivered() async throws {
    let harness = try await ScheduleHarness.make()
    try await harness.comraid.presentLocalNotification(
      .init(id: "shown", title: "Ping", body: "Now")
    )

    try await harness.comraid.cancel(id: "shown")

    #expect(harness.scheduler.cancelled == ["shown"])
    #expect(harness.scheduler.removedDelivered == ["shown"])
  }

  @Test func presentLocalNotificationTapEmitsOpenEventWithoutAck() async throws {
    let harness = try await ScheduleHarness.make()
    let opened = LocalOpenBox()
    _ = await harness.comraid.addNotificationOpenedListener { opened.append($0) }

    try await harness.comraid.presentLocalNotification(
      .init(
        id: "quiz-open",
        title: "Play now",
        body: "Your quiz is ready",
        userInfo: ["route": "quiz/1", "cr_delivery_id": "should-not-ack"],
        actions: [.init(id: "START_QUIZ", text: "Start Quiz")]
      )
    )

    let userInfo = try #require(harness.scheduler.presented.first?.userInfo)
    #expect(userInfo["cr_title"] == "Play now")
    #expect(userInfo["cr_body"] == "Your quiz is ready")
    #expect(userInfo["route"] == "quiz/1")
    #expect(userInfo["cr_delivery_id"] == nil)
    #expect(userInfo["cr_attribution_token"] == nil)
    #expect(userInfo["cr_actions"]?.contains("START_QUIZ") == true)

    await harness.comraid.handleNotificationOpen(userInfo: userInfo, actionId: "START_QUIZ")

    #expect(opened.events.count == 1)
    #expect(opened.events[0].title == "Play now")
    #expect(opened.events[0].body == "Your quiz is ready")
    #expect(opened.events[0].data == ["route": "quiz/1"])
    #expect(opened.events[0].actionId == "START_QUIZ")
    #expect(opened.events[0].deliveryId == nil)
    #expect(opened.events[0].attributionToken == nil)
    #expect(harness.transport.requests.isEmpty)
  }

  @Test func presentLocalNotificationBodyTapStashesInitialNotification() async throws {
    let harness = try await ScheduleHarness.make()

    try await harness.comraid.presentLocalNotification(
      .init(id: "cold", title: "Play now", body: "Your quiz is ready", userInfo: ["route": "quiz/1"])
    )
    let userInfo = try #require(harness.scheduler.presented.first?.userInfo)
    await harness.comraid.handleNotificationOpen(userInfo: userInfo, actionId: nil)

    let initial = await harness.comraid.getInitialNotification()
    #expect(initial?.title == "Play now")
    #expect(initial?.body == "Your quiz is ready")
    #expect(initial?.data == ["route": "quiz/1"])
    #expect(initial?.actionId == nil)
    #expect(await harness.comraid.getInitialNotification() == nil)
    #expect(harness.transport.requests.isEmpty)
  }

  @Test func scheduledLocalNotificationTapEmitsOpenEventWithoutAck() async throws {
    let harness = try await ScheduleHarness.make()
    let opened = LocalOpenBox()
    _ = await harness.comraid.addNotificationOpenedListener { opened.append($0) }

    try await harness.comraid.schedule(
      .init(
        notification: .init(
          id: "later",
          title: "Play later",
          body: "Quiz soon",
          userInfo: ["route": "quiz/2"],
          actions: [.init(id: "START_QUIZ", text: "Start Quiz")]
        ),
        triggerDate: harness.clock.now.addingTimeInterval(30)
      )
    )

    let userInfo = try #require(harness.scheduler.scheduled.first?.notification.userInfo)
    await harness.comraid.handleNotificationOpen(userInfo: userInfo, actionId: "START_QUIZ")

    #expect(opened.events[0].title == "Play later")
    #expect(opened.events[0].body == "Quiz soon")
    #expect(opened.events[0].data == ["route": "quiz/2"])
    #expect(opened.events[0].actionId == "START_QUIZ")
    #expect(harness.transport.requests.isEmpty)
  }

  @Test func olderPersistedNotificationDecodesWithoutActions() throws {
    let json = #"{"id":"a","title":"A","body":"B","userInfo":{}}"#
    let notification = try JSONDecoder().decode(ComRaidNotification.self, from: Data(json.utf8))
    #expect(notification.actions.isEmpty)
  }

  @Test func notificationActionsRoundTripThroughJSON() throws {
    let notification = ComRaidNotification(
      id: "quiz",
      title: "Play now",
      body: "Ready",
      actions: [.init(id: "START_QUIZ", text: "Start Quiz", icon: "play")]
    )
    let data = try JSONEncoder().encode(notification)
    #expect(try JSONDecoder().decode(ComRaidNotification.self, from: data) == notification)
  }
}

private final class LocalOpenBox: @unchecked Sendable {
  private let lock = NSLock()
  private(set) var events: [RemoteMessageEvent] = []
  func append(_ event: RemoteMessageEvent) {
    lock.withLock { events.append(event) }
  }
}

private struct ScheduleHarness {
  let comraid: ComRaid
  let scheduler: RecordingLocalNotificationScheduler
  let clock: MutableDateClock
  let transport: RecordingLocalAckTransport

  static func make() async throws -> ScheduleHarness {
    let comraid = ComRaid.isolatedForTests()
    await comraid.resetForTests()
    let scheduler = RecordingLocalNotificationScheduler()
    let clock = MutableDateClock(Date(timeIntervalSince1970: 1_000_000))
    let transport = RecordingLocalAckTransport()
    try await comraid.configureForTests(
      .init(
        appId: "cr_app_test",
        apnsEnvironment: .sandbox,
        storageSuiteName: "comraid.schedule.\(UUID().uuidString)"
      ),
      transport: transport,
      tokenProvider: FakeTokenProvider(token: "token"),
      subscriptionStore: InMemorySubscriptionStore(),
      localNotificationScheduler: scheduler,
      scheduleClock: { clock.now }
    )
    return ScheduleHarness(comraid: comraid, scheduler: scheduler, clock: clock, transport: transport)
  }
}

final class RecordingLocalNotificationScheduler: LocalNotificationScheduling, @unchecked Sendable {
  private let lock = NSLock()
  private(set) var scheduled: [ComRaidScheduleRequest] = []
  private(set) var presented: [ComRaidNotification] = []
  private(set) var presentedImmediate: [Bool] = []
  private(set) var registeredActionIds: [[String]] = []
  private(set) var cancelled: [String] = []
  private(set) var removedDelivered: [String] = []

  func schedule(_ request: ComRaidScheduleRequest) async throws {
    lock.withLock { scheduled.append(request) }
  }

  func present(_ notification: ComRaidNotification) async throws {
    lock.withLock {
      presented.removeAll { $0.id == notification.id }
      presented.append(notification)
      presentedImmediate.append(true)
    }
  }

  func registerActionCategories(_ actions: [ComRaidNotificationAction]) async {
    lock.withLock { registeredActionIds.append(actions.map(\.id)) }
  }

  func cancel(id: String) {
    lock.withLock { cancelled.append(id) }
  }

  func removeDelivered(id: String) {
    lock.withLock { removedDelivered.append(id) }
  }

  func clear() {
    lock.withLock {
      scheduled.removeAll()
      presented.removeAll()
      presentedImmediate.removeAll()
      registeredActionIds.removeAll()
      cancelled.removeAll()
      removedDelivered.removeAll()
    }
  }
}

final class MutableDateClock: @unchecked Sendable {
  private let lock = NSLock()
  private var _now: Date

  var now: Date {
    get { lock.withLock { _now } }
    set { lock.withLock { _now = newValue } }
  }

  init(_ now: Date) { _now = now }

  func advance(by interval: TimeInterval) {
    lock.withLock { _now = _now.addingTimeInterval(interval) }
  }
}

private final class RecordingLocalAckTransport: HttpTransport, @unchecked Sendable {
  private let lock = NSLock()
  private(set) var requests: [HttpRequest] = []

  func execute(_ request: HttpRequest) async throws -> HttpResponse {
    lock.withLock { requests.append(request) }
    return HttpResponse(statusCode: 200, body: Data("{}".utf8))
  }
}

private struct FakeTokenProvider: TokenProvider {
  let token: String
  func currentToken() async throws -> String { token }
}
