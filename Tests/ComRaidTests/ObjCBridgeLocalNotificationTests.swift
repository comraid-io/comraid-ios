import Foundation
import Testing
@testable import ComRaid

/// Seam: the Objective-C bridge (`ComRaidObjCBridge`) that React Native's iOS module calls for Local notifications.

private struct BridgeLocalTransport: HttpTransport {
  func execute(_ request: HttpRequest) async throws -> HttpResponse {
    HttpResponse(statusCode: 200, body: Data("{}".utf8))
  }
}

private struct BridgeLocalToken: TokenProvider {
  func currentToken() async throws -> String { "apns-token" }
}

extension SharedSDKTests {
  @Test func theBridgePresentsALocalNotificationWithActions() async throws {
    let scheduler = RecordingLocalNotificationScheduler()
    await ComRaid.shared.resetForTests()
    try await ComRaid.shared.configureForTests(
      .init(appId: "cr_app_test", apnsEnvironment: .sandbox, storageSuiteName: "comraid.bridge.\(UUID().uuidString)"),
      transport: BridgeLocalTransport(),
      tokenProvider: BridgeLocalToken(),
      subscriptionStore: InMemorySubscriptionStore(),
      localNotificationScheduler: scheduler
    )

    let error: NSError? = await withCheckedContinuation { continuation in
      ComRaidObjCBridge.shared.presentLocalNotification(
        id: "quiz",
        title: "Play now",
        body: "Your quiz is ready",
        userInfo: ["route": "quiz/1"],
        actions: [["id": "START_QUIZ", "text": "Start Quiz"]],
        sound: "default"
      ) { continuation.resume(returning: $0) }
    }

    #expect(error == nil)
    #expect(scheduler.presented.map(\.id) == ["quiz"])
    #expect(scheduler.presented.first?.actions.map(\.id) == ["START_QUIZ"])
    #expect(scheduler.presented.first?.userInfo["cr_title"] == "Play now")
  }

  @Test func theBridgeSchedulesALocalNotificationWithActionsAndSound() async throws {
    let scheduler = RecordingLocalNotificationScheduler()
    await ComRaid.shared.resetForTests()
    try await ComRaid.shared.configureForTests(
      .init(appId: "cr_app_test", apnsEnvironment: .sandbox, storageSuiteName: "comraid.bridge.\(UUID().uuidString)"),
      transport: BridgeLocalTransport(),
      tokenProvider: BridgeLocalToken(),
      subscriptionStore: InMemorySubscriptionStore(),
      localNotificationScheduler: scheduler
    )

    let error: NSError? = await withCheckedContinuation { continuation in
      ComRaidObjCBridge.shared.schedule(
        id: "later",
        title: "Play later",
        body: "Quiz soon",
        triggerAtMillis: (Date().timeIntervalSince1970 + 60) * 1_000,
        requestedPrecision: "inexact",
        fallbackPolicy: "fail",
        userInfo: ["route": "quiz/2"],
        pinned: false,
        pinnedDurationMillis: 0,
        actions: [["id": "START_QUIZ", "text": "Start Quiz"]],
        sound: "chime.caf"
      ) { _, err in
        continuation.resume(returning: err)
      }
    }

    #expect(error == nil)
    #expect(scheduler.scheduled.first?.notification.actions.map(\.id) == ["START_QUIZ"])
    #expect(scheduler.scheduled.first?.notification.sound == "chime.caf")
  }
}
