import Foundation
import Testing
@testable import ComRaid

@Suite(.serialized)
struct CountdownPinnedTests {
  @Test func receiveEventExposesCountdownAndPinnedAndRoundTrips() {
    let event = RemoteMessageMapper.toEvent(PushPayload.fromUserInfo([
      "cr_countdown_ends_at": "1800000000123",
      "cr_pinned_until": "1800000100000",
      "order": "1",
    ]))

    #expect(event.countdownEndsAt == Date(timeIntervalSince1970: 1_800_000_000.123))
    #expect(event.pinnedUntil == Date(timeIntervalSince1970: 1_800_000_100))
    #expect(event.data == ["order": "1"])
    #expect(RemoteMessageMapper.toEvent(RemoteMessageMapper.toPayload(event)) == event)
  }

  @Test func missingOrInvalidHintsAreNil() {
    for raw in ["", "soon", "0", "-5"] {
      let event = RemoteMessageMapper.toEvent(["cr_countdown_ends_at": raw, "cr_pinned_until": raw])
      #expect(event.countdownEndsAt == nil)
      #expect(event.pinnedUntil == nil)
    }
  }

  @Test func notificationDefaultsToUnpinnedForEightHours() {
    let notification = ComRaidNotification(id: "a", title: "A", body: "B")
    #expect(!notification.pinned)
    #expect(notification.pinnedDuration == 8 * 3600)
  }

  @Test func notificationPersistedByAnEarlierVersionStillDecodes() throws {
    let json = #"{"id":"a","title":"A","body":"B","userInfo":{}}"#
    let notification = try JSONDecoder().decode(ComRaidNotification.self, from: Data(json.utf8))
    #expect(!notification.pinned)
    #expect(notification.pinnedDuration == ComRaidNotification.defaultPinnedDuration)
  }

  @Test func scheduleAcceptsPinnedUpToTwentyFourHours() async throws {
    let (comraid, scheduler, _) = try await make()

    try await comraid.schedule(.init(
      notification: .init(id: "a", title: "A", body: "B", pinned: true, pinnedDuration: 24 * 3600),
      triggerDate: Date().addingTimeInterval(60)
    ))

    #expect(scheduler.scheduled.first?.notification.pinned == true)
    #expect(try await comraid.pendingSchedules().first?.notification.pinnedDuration == 24 * 3600)
  }

  @Test(arguments: [0, -1, 24 * 3600 + 1, .infinity, .nan] as [TimeInterval])
  func scheduleRejectsPinnedDurationOutOfRange(duration: TimeInterval) async throws {
    let (comraid, scheduler, _) = try await make()

    await #expect(throws: ComRaidError.self) {
      try await comraid.schedule(.init(
        notification: .init(id: "a", title: "A", body: "B", pinned: true, pinnedDuration: duration),
        triggerDate: Date().addingTimeInterval(60)
      ))
    }
    #expect(scheduler.scheduled.isEmpty)
  }

  @Test func countdownTimerIsLimitedToTwentyFourHours() async throws {
    let (comraid, scheduler, _) = try await make()
    let notification = ComRaidNotification(id: "t", title: "T", body: "Done")

    await #expect(throws: ComRaidError.invalidDuration("A countdown can be at most 24 hours")) {
      try await comraid.startTimer(
        id: "t", duration: 24 * 3600 + 1, notification: notification, showCountdown: true
      )
    }
    #expect(scheduler.scheduled.isEmpty)

    try await comraid.startTimer(id: "t", duration: 24 * 3600, notification: notification, showCountdown: true)
    // Without a countdown the timer has no such limit.
    try await comraid.startTimer(id: "long", duration: 48 * 3600, notification: notification)
    #expect(scheduler.scheduled.map(\.notification.id) == ["t", "long"])
  }

  @Test func removeNotificationRemovesShownPushesByDeliveryId() async throws {
    let (comraid, _, delivered) = try await make()
    delivered.shown = ["apns-uuid": "d1", "comraid.present.d1": "d1", "other": "d2"]

    await comraid.removeNotification(id: " d1 ")
    await comraid.removeNotification(id: "unknown")
    await comraid.removeNotification(id: "  ")

    #expect(delivered.shown == ["other": "d2"])
  }

  @Test func deliveredNotificationMatchesOnDeliveryId() {
    let userInfo: [AnyHashable: Any] = ["cr_delivery_id": "d1"]
    #expect(SystemDeliveredNotificationCenter.matches(userInfo, deliveryId: "d1"))
    #expect(!SystemDeliveredNotificationCenter.matches(userInfo, deliveryId: "d2"))
    #expect(!SystemDeliveredNotificationCenter.matches([:], deliveryId: "d1"))
  }

  private func make() async throws -> (ComRaid, RecordingLocalNotificationScheduler, FakeDeliveredCenter) {
    let comraid = ComRaid.isolatedForTests()
    await comraid.resetForTests()
    let scheduler = RecordingLocalNotificationScheduler()
    let delivered = FakeDeliveredCenter()
    try await comraid.configureForTests(
      .init(
        appId: "cr_app_test",
        apnsEnvironment: .sandbox,
        storageSuiteName: "comraid.pinned.\(UUID().uuidString)"
      ),
      transport: UnusedTransport(),
      tokenProvider: FakeTokenProvider(),
      subscriptionStore: InMemorySubscriptionStore(),
      localNotificationScheduler: scheduler,
      deliveredNotificationCenter: delivered
    )
    return (comraid, scheduler, delivered)
  }
}

/// Shown notifications as request identifier → delivery id.
private final class FakeDeliveredCenter: DeliveredNotificationCenter, @unchecked Sendable {
  var shown: [String: String] = [:]

  func identifiers(deliveryId: String) async -> [String] {
    shown.filter { $0.value == deliveryId }.map(\.key)
  }

  func remove(identifiers: [String]) {
    for identifier in identifiers { shown[identifier] = nil }
  }
}

private final class UnusedTransport: HttpTransport, @unchecked Sendable {
  func execute(_ request: HttpRequest) async throws -> HttpResponse {
    fatalError("HTTP should not be called")
  }
}

private struct FakeTokenProvider: TokenProvider {
  func currentToken() async throws -> String { "token" }
}
