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

  @Test func theBridgeRejectsANonDictionaryLocalNotificationAction() async throws {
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
        userInfo: [:],
        actions: [["id": "START_QUIZ", "text": "Start Quiz"], "not-an-object"],
        sound: nil
      ) { continuation.resume(returning: $0) }
    }

    #expect(error != nil)
    #expect(scheduler.presented.isEmpty)
  }

  @Test func theBridgeRejectsMoreThanThreeActionsEvenWhenSomeItemsAreMalformed() async throws {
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
        id: "too-many",
        title: "Play now",
        body: "Your quiz is ready",
        userInfo: [:],
        actions: [
          ["id": "a", "text": "A"],
          ["id": "b", "text": "B"],
          ["id": "c", "text": "C"],
          "not-an-object",
        ],
        sound: nil
      ) { continuation.resume(returning: $0) }
    }

    #expect(error != nil)
    #expect(scheduler.presented.isEmpty)
  }

  @Test func theBridgeReturnsTheSwiftValidationMessageForABlankTitle() async throws {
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
        id: "blank-title",
        title: "  ",
        body: "Your quiz is ready",
        userInfo: [:],
        actions: nil,
        sound: nil
      ) { continuation.resume(returning: $0) }
    }

    let nsError = try #require(error)
    #expect(nsError.localizedDescription.contains("Local notification title is required"))
    #expect(scheduler.presented.isEmpty)
  }
}

extension SharedSDKTests {
  @Test func theBridgeListenerIsNotAHandlerUntilJavaScriptSaysSo() async {
    let hub = RemoteReceiveHub.shared
    await ComRaid.shared.resetForTests()
    ComRaidObjCBridge.shared.resetForTests()
    ComRaidObjCBridge.shared.setEventEmitter { _, _ in }
    #expect(!hub.hasForegroundHandler())

    ComRaidObjCBridge.shared.setForegroundHandlerRegistered(true) { _ in }
    #expect(hub.hasForegroundHandler())

    // JavaScript reloads: its handlers are gone.
    ComRaidObjCBridge.shared.setEventEmitter { _, _ in }
    #expect(!hub.hasForegroundHandler())
    ComRaidObjCBridge.shared.resetForTests()
  }
}
