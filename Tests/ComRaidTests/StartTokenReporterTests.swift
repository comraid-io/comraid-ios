import Foundation
import Testing
@testable import ComRaid

@Suite(.serialized)
struct StartTokenReporterTests {
  @Test func sendsTheTokenOnceForTheSubscription() async throws {
    let (comraid, transport, store) = try await make()
    store.save(subscriptionId: "sub-1", credential: "cred-1")

    await comraid.startTokenReporter?.tokenArrived("abc123")
    await comraid.startTokenReporter?.flush()

    let requests = transport.requests
    #expect(requests.count == 1)
    #expect(requests.first?.method == "PUT")
    #expect(requests.first?.path == "/mobile/subscriptions/sub-1/live-activity-start-token")
    let body = try JSONSerialization.jsonObject(with: requests[0].body ?? Data()) as? [String: String]
    #expect(body == ["subscription_credential": "cred-1", "start_token": "abc123"])
  }

  @Test func waitsForASubscriptionThenSends() async throws {
    let (comraid, transport, store) = try await make()

    await comraid.startTokenReporter?.tokenArrived("abc123")
    #expect(transport.requests.isEmpty)

    store.save(subscriptionId: "sub-1", credential: "cred-1")
    await comraid.startTokenReporter?.flush()
    #expect(transport.requests.count == 1)
  }

  @Test func sendsAgainForANewSubscriptionAndForARotatedToken() async throws {
    let (comraid, transport, store) = try await make()
    store.save(subscriptionId: "sub-1", credential: "cred-1")
    await comraid.startTokenReporter?.tokenArrived("abc123")

    store.save(subscriptionId: "sub-2", credential: "cred-2")
    await comraid.startTokenReporter?.flush()
    await comraid.startTokenReporter?.tokenArrived("def456")

    #expect(transport.requests.map(\.path) == [
      "/mobile/subscriptions/sub-1/live-activity-start-token",
      "/mobile/subscriptions/sub-2/live-activity-start-token",
      "/mobile/subscriptions/sub-2/live-activity-start-token",
    ])
  }

  @Test func aFailedSendIsRetriedOnTheNextFlush() async throws {
    let (comraid, transport, store) = try await make()
    store.save(subscriptionId: "sub-1", credential: "cred-1")
    transport.status = 500

    await comraid.startTokenReporter?.tokenArrived("abc123")
    transport.status = 204
    await comraid.startTokenReporter?.flush()

    #expect(transport.requests.count == 2)
  }

  private func make() async throws -> (ComRaid, StartTokenTransport, InMemorySubscriptionStore) {
    let comraid = ComRaid.isolatedForTests()
    await comraid.resetForTests()
    let transport = StartTokenTransport()
    let store = InMemorySubscriptionStore()
    try await comraid.configureForTests(
      .init(
        appId: "cr_app_test",
        apnsEnvironment: .sandbox,
        storageSuiteName: "comraid.starttoken.\(UUID().uuidString)"
      ),
      transport: transport,
      tokenProvider: StartTokenTokenProvider(),
      subscriptionStore: store
    )
    return (comraid, transport, store)
  }
}

private final class StartTokenTransport: HttpTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var recorded: [HttpRequest] = []
  private var _status = 204
  var requests: [HttpRequest] { lock.withLock { recorded } }
  var status: Int {
    get { lock.withLock { _status } }
    set { lock.withLock { _status = newValue } }
  }

  func execute(_ request: HttpRequest) async throws -> HttpResponse {
    lock.withLock {
      recorded.append(request)
      return HttpResponse(statusCode: _status, body: Data("{}".utf8), headers: [:])
    }
  }
}

private struct StartTokenTokenProvider: TokenProvider {
  func currentToken() async throws -> String { "token" }
}
