import Foundation
import Testing
@testable import ComRaid

/// Seam: the Objective-C bridge (`ComRaidObjCBridge`, `ComraidBridge` in Objective-C) that React Native's iOS module calls to start a timer.

private struct NoopBridgeTransport: HttpTransport {
  func execute(_ request: HttpRequest) async throws -> HttpResponse {
    HttpResponse(statusCode: 200, body: Data("{}".utf8))
  }
}

private struct BridgeTokenProvider: TokenProvider {
  func currentToken() async throws -> String { "apns-token" }
}

private struct BridgeResult: Sendable {
  let id: String?
  let errorCode: Int?
}

private func startTimer(style: String) async throws -> BridgeResult {
  await ComRaid.shared.resetForTests()
  try await ComRaid.shared.configureForTests(
    .init(appId: "cr_app_test", apnsEnvironment: .sandbox, storageSuiteName: "comraid.bridge.\(UUID().uuidString)"),
    transport: NoopBridgeTransport(),
    tokenProvider: BridgeTokenProvider(),
    subscriptionStore: InMemorySubscriptionStore(),
    localNotificationScheduler: RecordingLocalNotificationScheduler()
  )
  return await withCheckedContinuation { continuation in
    ComRaidObjCBridge.shared.startTimer(
      id: "t",
      title: "Sale",
      body: "Ends soon",
      durationMillis: 120_000,
      requestedPrecision: "inexact",
      fallbackPolicy: "fail",
      userInfo: [:],
      showCountdown: true,
      countdownStyle: style,
      pinned: false,
      pinnedDurationMillis: 0
    ) { value, error in
      continuation.resume(returning: BridgeResult(id: value?["id"] as? String, errorCode: error?.code))
    }
  }
}

extension SharedSDKTests {
  @Test func theBridgeStartsATimerWithARightSideCountdown() async throws {
    let result = try await startTimer(style: "rightSide")
    #expect(result.errorCode == nil)
    #expect(result.id == "t")
    let timers = try await ComRaid.shared.timers()
    #expect(timers.first?.countdownStyle == .rightSide)
  }

  @Test func theBridgeRejectsAnUnknownCountdownStyle() async throws {
    let result = try await startTimer(style: "sideways")
    #expect(result.id == nil)
    #expect(result.errorCode == 1004)
  }
}
