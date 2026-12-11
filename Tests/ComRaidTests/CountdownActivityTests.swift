import Foundation
import Testing
@testable import ComRaid

@Suite(.serialized)
struct CountdownActivityTests {
  private let notification = ComRaidNotification(id: "t", title: "Pasta", body: "Time is up")

  @Test func timerWithShowCountdownStartsTheLiveActivity() async throws {
    let (comraid, activities) = try await make()

    let timer = try await comraid.startTimer(id: "t", duration: 120, notification: notification, showCountdown: true)

    #expect(timer.showCountdown)
    let started = await activities.started
    #expect(started.count == 1)
    #expect(started.first?.id == "t")
    #expect(started.first?.title == "Pasta")
    #expect(started.first?.endsAt == timer.targetDate)
  }

  @Test func timerWithoutShowCountdownStartsNoLiveActivity() async throws {
    let (comraid, activities) = try await make()

    try await comraid.startTimer(id: "t", duration: 120, notification: notification)

    #expect(await activities.started.isEmpty)
  }

  @Test func pauseCancelAndResumeFollowTheCountdown() async throws {
    let (comraid, activities) = try await make()
    try await comraid.startTimer(id: "t", duration: 120, notification: notification, showCountdown: true)

    try await comraid.pauseTimer(id: "t")
    await activities.settle()
    #expect(await activities.ended == ["t"])

    try await comraid.resumeTimer(id: "t")
    #expect(await activities.started.count == 2)

    try await comraid.cancelTimer(id: "t")
    await activities.settle()
    #expect(await activities.ended == ["t", "t"])
  }

  @Test func timerStillFiresItsNotificationWhenNoLiveActivityCanStart() async throws {
    let scheduler = RecordingLocalNotificationScheduler()
    let (comraid, activities) = try await make(scheduler: scheduler, canStart: false)

    try await comraid.startTimer(id: "t", duration: 120, notification: notification, showCountdown: true)

    #expect(await activities.started.count == 1)
    #expect(scheduler.scheduled.map(\.notification.id) == ["t"])
  }

  @Test func rightSideCountdownIsItsOwnEndingAndSchedulesNoNotification() async throws {
    let scheduler = RecordingLocalNotificationScheduler()
    let (comraid, activities) = try await make(scheduler: scheduler)

    let timer = try await comraid.startTimer(
      id: "t", duration: 120, notification: notification, showCountdown: true, countdownStyle: .rightSide)

    #expect(timer.countdownStyle == .rightSide)
    #expect(await activities.started.count == 1)
    #expect(scheduler.scheduled.isEmpty)
  }

  @Test func rightSideCountdownFallsBackToANotificationWhenNoLiveActivityCanStart() async throws {
    let scheduler = RecordingLocalNotificationScheduler()
    let (comraid, _) = try await make(scheduler: scheduler, canStart: false)

    try await comraid.startTimer(
      id: "t", duration: 120, notification: notification, showCountdown: true, countdownStyle: .rightSide)

    #expect(scheduler.scheduled.map(\.notification.id) == ["t"])
  }

  @Test func foregroundEndsCountdownsThatHavePassed() async throws {
    let (comraid, activities) = try await make()
    await comraid.handleAppForegroundForTests()
    #expect(await activities.expiredChecks == 1)
  }

  @Test func timerSavedByAnEarlierVersionDecodesWithoutACountdown() throws {
    let json = #"""
    {"id":"t","notification":{"id":"t","title":"A","body":"B","userInfo":{}},"state":"running","remainingDuration":60}
    """#
    let timer = try JSONDecoder().decode(ComRaidTimer.self, from: Data(json.utf8))
    #expect(!timer.showCountdown)
  }

  private func make(
    scheduler: RecordingLocalNotificationScheduler = .init(),
    canStart: Bool = true
  ) async throws -> (ComRaid, FakeCountdownActivities) {
    let comraid = ComRaid.isolatedForTests()
    await comraid.resetForTests()
    let activities = FakeCountdownActivities(canStart: canStart)
    try await comraid.configureForTests(
      .init(
        appId: "cr_app_test",
        apnsEnvironment: .sandbox,
        storageSuiteName: "comraid.countdown.\(UUID().uuidString)"
      ),
      transport: UnusedCountdownTransport(),
      tokenProvider: CountdownTokenProvider(),
      subscriptionStore: InMemorySubscriptionStore(),
      localNotificationScheduler: scheduler,
      countdownActivities: activities
    )
    return (comraid, activities)
  }
}

private actor FakeCountdownActivities: CountdownActivityControlling {
  struct Started: Equatable { let id: String; let title: String; let endsAt: Date }

  let canStart: Bool
  private(set) var started: [Started] = []
  private(set) var ended: [String] = []
  private(set) var expiredChecks = 0

  init(canStart: Bool) { self.canStart = canStart }

  func start(id: String, title: String, body: String, endsAt: Date, style: ComRaidCountdownStyle) -> Bool {
    started.append(.init(id: id, title: title, endsAt: endsAt))
    return canStart
  }

  func end(id: String) { ended.append(id) }

  func endExpired(now: Date) { expiredChecks += 1 }

  /// `pauseTimer` and `cancelTimer` end the countdown in a task: let it run.
  func settle() async { try? await Task.sleep(nanoseconds: 50_000_000) }
}

private final class UnusedCountdownTransport: HttpTransport, @unchecked Sendable {
  func execute(_ request: HttpRequest) async throws -> HttpResponse {
    fatalError("HTTP should not be called")
  }
}

private struct CountdownTokenProvider: TokenProvider {
  func currentToken() async throws -> String { "token" }
}
