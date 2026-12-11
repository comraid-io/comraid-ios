import Foundation
import Testing
@testable import ComRaid

@Suite(.serialized)
struct ComRaidTokenRetryTests {
  @Test func failedTokenRefreshSetsDirtyFlagAndForegroundRetryClearsIt() async throws {
    let harness = try await TokenRetryHarness.make()
    harness.transport.tokenStatus = 503

    await harness.comraid.setAPNsDeviceToken(Data([0x01, 0x02]))
    #expect(await harness.comraid.isTokenDirtyForTests)
    #expect(harness.transport.tokenRequestCount == 1)

    // Still failing on foreground: flag stays.
    await harness.comraid.handleAppForegroundForTests()
    #expect(harness.transport.tokenRequestCount == 2)
    #expect(await harness.comraid.isTokenDirtyForTests)

    harness.transport.tokenStatus = 200
    await harness.comraid.handleAppForegroundForTests()
    #expect(harness.transport.tokenRequestCount == 3)
    #expect(await harness.comraid.isTokenDirtyForTests == false)

    await harness.comraid.handleAppForegroundForTests()
    #expect(harness.transport.tokenRequestCount == 3)
  }

  @Test func successfulTokenRefreshLeavesFlagClear() async throws {
    let harness = try await TokenRetryHarness.make()
    harness.transport.tokenStatus = 200

    await harness.comraid.setAPNsDeviceToken(Data([0x01, 0x02]))

    #expect(await harness.comraid.isTokenDirtyForTests == false)
    await harness.comraid.handleAppForegroundForTests()
    #expect(harness.transport.tokenRequestCount == 1)
  }
}

private final class TokenRoutingTransport: HttpTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var _tokenStatus = 200
  private var _count = 0
  var tokenStatus: Int {
    get { lock.withLock { _tokenStatus } }
    set { lock.withLock { _tokenStatus = newValue } }
  }
  var tokenRequestCount: Int { lock.withLock { _count } }

  func execute(_ request: HttpRequest) async throws -> HttpResponse {
    if request.path.hasSuffix("/token") {
      return lock.withLock {
        _count += 1
        if _tokenStatus == 200 {
          return HttpResponse(
            statusCode: 200,
            body: Data(#"{"subscription_id":"sub-1","anonymous":true,"platform":"ios","provider":"apns","verified":false,"token_version":2}"#.utf8)
          )
        }
        return HttpResponse(statusCode: _tokenStatus, body: Data("{}".utf8))
      }
    }
    if request.path.hasSuffix("/in-app-messages") {
      return HttpResponse(statusCode: 200, body: Data(#"{"messages":[]}"#.utf8))
    }
    return HttpResponse(statusCode: 500, body: Data("{}".utf8))
  }
}

private struct TokenRetryHarness {
  let comraid: ComRaid
  let transport: TokenRoutingTransport

  static func make() async throws -> TokenRetryHarness {
    let comraid = ComRaid.isolatedForTests()
    await comraid.resetForTests()
    let transport = TokenRoutingTransport()
    let store = InMemorySubscriptionStore()
    store.save(subscriptionId: "sub-1", credential: "cred-1")
    try await comraid.configureForTests(
      .init(
        appId: "cr_app_test",
        apnsEnvironment: .sandbox,
        storageSuiteName: "comraid.tokenretry.\(UUID().uuidString)"
      ),
      transport: transport,
      tokenProvider: StoredAPNsTokenProvider(),
      subscriptionStore: store
    )
    return TokenRetryHarness(comraid: comraid, transport: transport)
  }
}
