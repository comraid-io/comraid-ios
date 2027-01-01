import Foundation
import Testing
@testable import ComRaid

/// The server detached this device, so it refuses the stored Subscription: the SDK registers a fresh one.
struct ComRaidDetachRecoveryTests {
  struct Answer: Sendable, CustomTestStringConvertible {
    let status: Int
    let code: String
    var testDescription: String { "\(status) \(code)" }
    var response: HttpResponse { .failure(status, code) }
  }

  static let gone = [
    Answer(status: 401, code: "unauthorized"),
    Answer(status: 404, code: "not_found"),
    Answer(status: 409, code: "subscription_inactive"),
  ]

  static let others = [
    Answer(status: 401, code: "jwt_required"),
    Answer(status: 401, code: "jwt_invalid"),
    Answer(status: 401, code: "jwt_expired"),
    Answer(status: 401, code: "jwt_mismatch"),
    Answer(status: 403, code: "identity_key_required"),
    Answer(status: 404, code: "something_else"),
    Answer(status: 500, code: "internal_error"),
  ]

  @Test(arguments: gone)
  func loginRegistersAFreshSubscriptionAndTriesOnceMore(answer: Answer) async throws {
    let (comraid, server, store) = try await make(onOld: answer.response)

    try await comraid.login(externalUserId: "ravi", jwt: "jwt-ravi")

    #expect(server.paths == [
      "/mobile/subscriptions/sub-old/login", "/mobile/subscriptions", "/mobile/subscriptions/sub-1/login",
    ])
    let retry = try #require(server.lastBody)
    #expect(retry["external_user_id"] as? String == "ravi")
    #expect(retry["jwt"] as? String == "jwt-ravi")
    #expect(retry["subscription_credential"] as? String == "cred-1")
    #expect(store.subscriptionId == "sub-1")
    #expect(store.credential == "cred-1")
    #expect(store.externalUserId == "ravi")
  }

  @Test func loginGivesUpAfterOneRecovery() async throws {
    let (comraid, server, store) = try await make(onOld: .failure(401, "unauthorized"))
    server.onFresh = .failure(401, "unauthorized")

    await #expect(throws: ComRaidError.apiError("unauthorized")) { try await comraid.login(externalUserId: "ravi") }

    #expect(server.paths.count == 3)
    #expect(store.externalUserId == nil)
  }

  @Test(arguments: others)
  func loginPassesOtherRefusalsOn(answer: Answer) async throws {
    let (comraid, server, store) = try await make(onOld: answer.response)

    await #expect(throws: ComRaidError.apiError(answer.code)) { try await comraid.login(externalUserId: "ravi") }

    #expect(server.paths == ["/mobile/subscriptions/sub-old/login"])
    expectOldStateKept(store)
  }

  @Test func aWrongAppIdChangesNothing() async throws {
    let (comraid, server, store) = try await make(onOld: .failure(401, "unauthorized"))
    server.onRegister = .failure(401, "unauthorized", message: "Invalid App ID")

    await #expect(throws: ComRaidError.apiError("Invalid App ID")) { try await comraid.login(externalUserId: "ravi") }
    expectOldStateKept(store)
    await #expect(throws: ComRaidError.apiError("Invalid App ID")) { try await comraid.logout() }
    expectOldStateKept(store)
  }

  @Test(arguments: gone)
  func logoutCountsAsLoggedOut(answer: Answer) async throws {
    let (comraid, server, store) = try await make(onOld: answer.response)

    try await comraid.logout()

    #expect(server.paths == ["/mobile/subscriptions/sub-old/logout", "/mobile/subscriptions"])
    expectFreshAndAnonymous(store)
  }

  @Test(arguments: gone)
  func foregroundReplacesTheSubscriptionWithoutLoggingTheUserBackIn(answer: Answer) async throws {
    let (comraid, server, store) = try await make(onOld: answer.response)

    await comraid.handleAppForegroundForTests()

    #expect(server.paths == ["/mobile/subscriptions/sub-old/session", "/mobile/subscriptions"])
    expectFreshAndAnonymous(store)
    await #expect(throws: ComRaidError.notReady) { try await comraid.setAttributes(["plan": "pro"]) }
  }

  @Test func registerAfterADetachForgetsTheOldUser() async throws {
    let (comraid, _, store) = try await make()

    try await comraid.register()

    expectFreshAndAnonymous(store)
  }

  @Test func registerOfTheSameSubscriptionKeepsTheUser() async throws {
    let (comraid, server, store) = try await make()
    server.onRegister = HttpResponse(statusCode: 200, body: Data(#"{"subscription_id":"sub-old"}"#.utf8))

    try await comraid.register()

    expectOldStateKept(store)
  }

  @Test func callsThatFailTogetherRegisterOnce() async throws {
    let (comraid, server, store) = try await make(onOld: .failure(401, "unauthorized"))
    server.holdOldAnswersUntil = 2

    async let first: Void = comraid.login(externalUserId: "ravi")
    async let second: Void = comraid.login(externalUserId: "ravi")
    _ = try await (first, second)

    #expect(server.paths.filter { $0 == "/mobile/subscriptions" }.count == 1)
    #expect(store.subscriptionId == "sub-1")
    #expect(store.externalUserId == "ravi")
  }

  private func make(
    onOld: HttpResponse = HttpResponse(statusCode: 200, body: Data("{}".utf8))
  ) async throws -> (ComRaid, FakeServer, InMemorySubscriptionStore) {
    let server = FakeServer(onOld: onOld)
    let store = InMemorySubscriptionStore()
    store.save(subscriptionId: "sub-old", credential: "cred-old")
    store.setExternalUserId("asha")
    let comraid = ComRaid.isolatedForTests()
    try await comraid.configureForTests(
      .init(appId: "cr_app_test", apnsEnvironment: .sandbox),
      transport: server,
      tokenProvider: FixedToken(),
      subscriptionStore: store
    )
    return (comraid, server, store)
  }

  private func expectOldStateKept(_ store: InMemorySubscriptionStore) {
    #expect(store.subscriptionId == "sub-old")
    #expect(store.credential == "cred-old")
    #expect(store.externalUserId == "asha")
  }

  private func expectFreshAndAnonymous(_ store: InMemorySubscriptionStore) {
    #expect(store.subscriptionId == "sub-1")
    #expect(store.credential == "cred-1")
    #expect(store.externalUserId == nil)
  }
}

private struct FixedToken: TokenProvider {
  func currentToken() async throws -> String { "apns-token" }
}

/// Answers by path: the detached Subscription, a register, or the fresh Subscription.
private final class FakeServer: HttpTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var requests: [HttpRequest] = []
  private var registered = 0
  private var oldCalls = 0
  private let onOld: HttpResponse
  var onFresh = HttpResponse(statusCode: 200, body: Data("{}".utf8))
  var onRegister: HttpResponse?
  /// Answer for the detached Subscription only once this many calls are waiting.
  var holdOldAnswersUntil = 1

  init(onOld: HttpResponse) { self.onOld = onOld }

  var paths: [String] { lock.withLock { requests.map(\.path) } }

  var lastBody: [String: Any]? {
    lock.withLock { requests.last?.body }
      .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
  }

  func execute(_ request: HttpRequest) async throws -> HttpResponse {
    if request.path.hasSuffix("/in-app-messages") {
      return HttpResponse(statusCode: 200, body: Data(#"{"messages":[]}"#.utf8))
    }
    let isOld = request.path.contains("/sub-old/")
    lock.withLock {
      requests.append(request)
      if isOld { oldCalls += 1 }
    }
    if request.path == "/mobile/subscriptions" {
      if let onRegister { return onRegister }
      let number = lock.withLock { registered += 1; return registered }
      let body = #"{"subscription_id":"sub-\#(number)","subscription_credential":"cred-\#(number)","anonymous":true}"#
      return HttpResponse(statusCode: 201, body: Data(body.utf8))
    }
    guard isOld else { return onFresh }
    while lock.withLock({ oldCalls < holdOldAnswersUntil }) { try await Task.sleep(nanoseconds: 1_000_000) }
    return onOld
  }
}

private extension HttpResponse {
  static func failure(_ status: Int, _ code: String, message: String? = nil) -> HttpResponse {
    HttpResponse(statusCode: status, body: Data(#"{"error":{"code":"\#(code)","message":"\#(message ?? code)"}}"#.utf8))
  }
}
