import Foundation
import Testing
import UserNotifications
@testable import ComRaid

/// Seam: public SDK register / token sync / foreground / permission prompt, observed as mobile HTTP bodies.

@Test func registerSendsCurrentPermissionFields() async throws {
  let harness = try await PermissionHarness.make(
    status: .authorized,
    enabled: true
  )
  harness.transport.nextResponse = HttpResponse(
    statusCode: 201,
    body: Data(#"{"subscription_id":"sub-new","subscription_credential":"cred-new","channel":"push","anonymous":true,"platform":"ios","provider":"apns"}"#.utf8)
  )

  try await harness.comraid.register()

  let body = try jsonBody(harness.transport.requests.single())
  #expect(body["authorization_status"] as? String == "authorized")
  #expect(body["notifications_enabled"] as? Bool == true)
}

@Test func registerSendsDeniedPermissionFields() async throws {
  let harness = try await PermissionHarness.make(
    status: .denied,
    enabled: false
  )
  harness.transport.nextResponse = HttpResponse(
    statusCode: 201,
    body: Data(#"{"subscription_id":"sub-new","subscription_credential":"cred-new","channel":"push","anonymous":true,"platform":"ios","provider":"apns"}"#.utf8)
  )

  try await harness.comraid.register()

  let body = try jsonBody(harness.transport.requests.single())
  #expect(body["authorization_status"] as? String == "denied")
  #expect(body["notifications_enabled"] as? Bool == false)
}

@Test func registerSendsNotDeterminedProvisionalEphemeralAndUnknown() async throws {
  for (status, wire) in [
    (ComRaidAuthorizationStatus.notDetermined, "notDetermined"),
    (.provisional, "provisional"),
    (.ephemeral, "ephemeral"),
    (.unknown, "unknown"),
  ] {
    let harness = try await PermissionHarness.make(status: status, enabled: status == .provisional)
    harness.transport.nextResponse = HttpResponse(
      statusCode: 201,
      body: Data(#"{"subscription_id":"sub-new","subscription_credential":"cred-new","channel":"push","anonymous":true,"platform":"ios","provider":"apns"}"#.utf8)
    )

    try await harness.comraid.register()

    let body = try jsonBody(harness.transport.requests.single())
    #expect(body["authorization_status"] as? String == wire)
  }
}

@Test func tokenSyncSendsCurrentPermissionFields() async throws {
  let harness = try await PermissionHarness.make(
    status: .provisional,
    enabled: true
  )
  harness.store.save(subscriptionId: "sub-1", credential: "cred-1")
  harness.transport.nextResponse = HttpResponse(
    statusCode: 200,
    body: Data(#"{"subscription_id":"sub-1","anonymous":true,"platform":"ios","provider":"apns","verified":false,"token_version":2}"#.utf8)
  )

  try await harness.comraid.onPushTokenRefresh()

  let request = harness.transport.requests.single()
  #expect(request.path == "/mobile/subscriptions/sub-1/token")
  let body = try jsonBody(request)
  #expect(body["authorization_status"] as? String == "provisional")
  #expect(body["notifications_enabled"] as? Bool == true)
}

@Test func tokenSyncWithoutCredentialRegistersWithPermissionFields() async throws {
  let harness = try await PermissionHarness.make(
    status: .ephemeral,
    enabled: true
  )
  harness.transport.nextResponse = HttpResponse(
    statusCode: 201,
    body: Data(#"{"subscription_id":"sub-3","subscription_credential":"cred-3","channel":"push","anonymous":true,"platform":"ios","provider":"apns"}"#.utf8)
  )

  try await harness.comraid.onPushTokenRefresh()

  #expect(harness.transport.requests.single().path == "/mobile/subscriptions")
  let body = try jsonBody(harness.transport.requests.single())
  #expect(body["authorization_status"] as? String == "ephemeral")
  #expect(body["notifications_enabled"] as? Bool == true)
}

@Test func foregroundAfterDebouncePostsSessionWithPermissionFields() async throws {
  let harness = try await PermissionHarness.make(
    status: .authorized,
    enabled: true
  )
  harness.store.save(subscriptionId: "sub-1", credential: "cred-1")
  harness.transport.nextResponse = HttpResponse(
    statusCode: 200,
    body: Data(#"{"subscription_id":"sub-1","session_count":2,"last_seen_at":"2026-01-01T00:00:00Z"}"#.utf8)
  )

  await harness.comraid.handleAppBackgroundForTests()
  harness.clock.now += 30 * 60 + 1
  await harness.comraid.handleAppForegroundForTests()

  let request = harness.transport.requests.single()
  #expect(request.path == "/mobile/subscriptions/sub-1/session")
  let body = try jsonBody(request)
  #expect(body["authorization_status"] as? String == "authorized")
  #expect(body["notifications_enabled"] as? Bool == true)
}

@Test func foregroundSendsPermissionWhenChangedEvenIfSessionIsDebounced() async throws {
  let harness = try await PermissionHarness.make(
    status: .authorized,
    enabled: true
  )
  harness.transport.nextResponse = HttpResponse(
    statusCode: 201,
    body: Data(#"{"subscription_id":"sub-new","subscription_credential":"cred-new","channel":"push","anonymous":true,"platform":"ios","provider":"apns"}"#.utf8)
  )

  try await harness.comraid.register()
  harness.transport.clearRequests()
  harness.transport.nextResponse = HttpResponse(
    statusCode: 200,
    body: Data(#"{"subscription_id":"sub-new","anonymous":true,"platform":"ios","provider":"apns"}"#.utf8)
  )

  harness.permission.set(status: .denied, enabled: false)
  await harness.comraid.handleAppBackgroundForTests()
  harness.clock.now += 5 * 60
  await harness.comraid.handleAppForegroundForTests()

  let request = harness.transport.requests.single()
  #expect(request.path == "/mobile/subscriptions")
  #expect(!request.path.hasSuffix("/session"))
  let body = try jsonBody(request)
  #expect(body["subscription_credential"] as? String == "cred-new")
  #expect(body["authorization_status"] as? String == "denied")
  #expect(body["notifications_enabled"] as? Bool == false)
}

@Test func permissionOnlyForegroundDoesNotPostSession() async throws {
  let harness = try await PermissionHarness.make(
    status: .authorized,
    enabled: true
  )
  harness.transport.nextResponse = HttpResponse(
    statusCode: 201,
    body: Data(#"{"subscription_id":"sub-new","subscription_credential":"cred-new","channel":"push","anonymous":true,"platform":"ios","provider":"apns"}"#.utf8)
  )
  try await harness.comraid.register()
  harness.transport.clearRequests()
  harness.transport.nextResponse = HttpResponse(
    statusCode: 200,
    body: Data(#"{"subscription_id":"sub-new","anonymous":true,"platform":"ios","provider":"apns"}"#.utf8)
  )

  harness.permission.set(status: .denied, enabled: false)
  await harness.comraid.handleAppBackgroundForTests()
  harness.clock.now += 5 * 60
  await harness.comraid.handleAppForegroundForTests()

  #expect(harness.transport.requests.contains { $0.path.hasSuffix("/session") } == false)
  #expect(harness.transport.requests.single().path == "/mobile/subscriptions")
}

@Test func foregroundWithinDebounceSkipsWhenPermissionUnchanged() async throws {
  let harness = try await PermissionHarness.make(
    status: .authorized,
    enabled: true
  )
  harness.transport.nextResponse = HttpResponse(
    statusCode: 201,
    body: Data(#"{"subscription_id":"sub-new","subscription_credential":"cred-new","channel":"push","anonymous":true,"platform":"ios","provider":"apns"}"#.utf8)
  )
  try await harness.comraid.register()
  harness.transport.clearRequests()
  harness.transport.nextResponse = HttpResponse(
    statusCode: 200,
    body: Data(#"{"subscription_id":"sub-new","session_count":2,"last_seen_at":"2026-01-01T00:00:00Z"}"#.utf8)
  )

  await harness.comraid.handleAppBackgroundForTests()
  harness.clock.now += 5 * 60
  await harness.comraid.handleAppForegroundForTests()

  #expect(harness.transport.requests.isEmpty)
}

@Test func permissionPromptCompletionSendsResultingFields() async throws {
  let harness = try await PermissionHarness.make(
    status: .notDetermined,
    enabled: false
  )
  harness.store.save(subscriptionId: "sub-1", credential: "cred-1")
  harness.permission.grantOnRequest(status: .authorized, enabled: true)
  harness.transport.nextResponse = HttpResponse(
    statusCode: 200,
    body: Data(#"{"subscription_id":"sub-1","anonymous":true,"platform":"ios","provider":"apns"}"#.utf8)
  )

  let granted = try await harness.comraid.requestPermission()

  #expect(granted)
  let request = harness.transport.requests.single()
  #expect(request.path == "/mobile/subscriptions")
  #expect(!request.path.hasSuffix("/session"))
  let body = try jsonBody(request)
  #expect(body["subscription_credential"] as? String == "cred-1")
  #expect(body["authorization_status"] as? String == "authorized")
  #expect(body["notifications_enabled"] as? Bool == true)
}

@Test func permissionPromptDenySendsResultingFieldsWhenSubscriptionExists() async throws {
  let harness = try await PermissionHarness.make(
    status: .notDetermined,
    enabled: false
  )
  harness.store.save(subscriptionId: "sub-1", credential: "cred-1")
  harness.permission.denyOnRequest()
  harness.transport.nextResponse = HttpResponse(
    statusCode: 200,
    body: Data(#"{"subscription_id":"sub-1","anonymous":true,"platform":"ios","provider":"apns"}"#.utf8)
  )

  let granted = try await harness.comraid.requestPermission()

  #expect(!granted)
  let request = harness.transport.requests.single()
  #expect(request.path == "/mobile/subscriptions")
  #expect(!request.path.hasSuffix("/session"))
  let body = try jsonBody(request)
  #expect(body["authorization_status"] as? String == "denied")
  #expect(body["notifications_enabled"] as? Bool == false)
}

@Test func lastSyncedPermissionSurvivesProcessDeath() async throws {
  let suite = "comraid.test.permission.\(UUID().uuidString)"
  defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

  let first = try await PermissionHarness.make(
    status: .authorized,
    enabled: true,
    suiteName: suite
  )
  first.transport.nextResponse = HttpResponse(
    statusCode: 201,
    body: Data(#"{"subscription_id":"sub-new","subscription_credential":"cred-new","channel":"push","anonymous":true,"platform":"ios","provider":"apns"}"#.utf8)
  )
  try await first.comraid.register()

  let persisted = ComRaidStore(suiteName: suite).lastSyncedPermission()
  #expect(persisted?.authorizationStatus == .authorized)
  #expect(persisted?.notificationsEnabled == true)

  let restarted = try await PermissionHarness.make(
    status: .authorized,
    enabled: true,
    suiteName: suite,
    store: first.store,
    transport: first.transport,
    clock: first.clock,
    permission: first.permission
  )
  restarted.transport.clearRequests()
  restarted.transport.nextResponse = HttpResponse(
    statusCode: 200,
    body: Data(#"{"subscription_id":"sub-new","session_count":2,"last_seen_at":"2026-01-01T00:00:00Z"}"#.utf8)
  )

  // Cold start records a session. After that, unchanged permission must stay quiet
  // even though the previous process's in-memory snapshot is gone.
  await restarted.comraid.handleAppForegroundForTests()
  #expect(restarted.transport.requests.single().path == "/mobile/subscriptions/sub-new/session")
  restarted.transport.clearRequests()

  await restarted.comraid.handleAppBackgroundForTests()
  restarted.clock.now += 5 * 60
  await restarted.comraid.handleAppForegroundForTests()

  #expect(restarted.transport.requests.isEmpty)
}

@Test func permissionPromptWithoutSubscriptionDoesNotPost() async throws {
  let harness = try await PermissionHarness.make(
    status: .notDetermined,
    enabled: false
  )
  harness.permission.grantOnRequest(status: .authorized, enabled: true)

  let granted = try await harness.comraid.requestPermission()

  #expect(granted)
  #expect(harness.transport.requests.isEmpty)
}

private func jsonBody(_ request: HttpRequest) throws -> [String: Any] {
  try JSONSerialization.jsonObject(with: #require(request.body)) as! [String: Any]
}

private final class TestClock: @unchecked Sendable {
  var now: TimeInterval = 1_000_000
}

private struct PermissionHarness {
  let comraid: ComRaid
  let transport: PermissionRecordingTransport
  let store: InMemorySubscriptionStore
  let clock: TestClock
  let permission: FakePermissionSource
  let suiteName: String

  static func make(
    status: ComRaidAuthorizationStatus,
    enabled: Bool,
    suiteName: String = "comraid.test.permission.\(UUID().uuidString)",
    store: InMemorySubscriptionStore? = nil,
    transport: PermissionRecordingTransport? = nil,
    clock: TestClock? = nil,
    permission: FakePermissionSource? = nil
  ) async throws -> PermissionHarness {
    let comraid = ComRaid.isolatedForTests()
    let transport = transport ?? PermissionRecordingTransport()
    let store = store ?? InMemorySubscriptionStore()
    let clock = clock ?? TestClock()
    let permission = permission ?? FakePermissionSource(status: status, enabled: enabled)
    try await comraid.configureForTests(
      .init(appId: "cr_app_test", apnsEnvironment: .sandbox, storageSuiteName: suiteName),
      transport: transport,
      tokenProvider: PermissionFakeTokenProvider(token: "apns-token-1"),
      subscriptionStore: store,
      clock: { clock.now },
      permissionSource: permission
    )
    return PermissionHarness(
      comraid: comraid,
      transport: transport,
      store: store,
      clock: clock,
      permission: permission,
      suiteName: suiteName
    )
  }
}

final class FakePermissionSource: NotificationPermissionSource, @unchecked Sendable {
  private let lock = NSLock()
  private var status: ComRaidAuthorizationStatus
  private var enabled: Bool
  private var requestOutcome: RequestOutcome = .unchanged

  private enum RequestOutcome {
    case unchanged
    case grant(ComRaidAuthorizationStatus, Bool)
    case deny
  }

  init(status: ComRaidAuthorizationStatus, enabled: Bool) {
    self.status = status
    self.enabled = enabled
  }

  func set(status: ComRaidAuthorizationStatus, enabled: Bool) {
    lock.withLock {
      self.status = status
      self.enabled = enabled
    }
  }

  func grantOnRequest(status: ComRaidAuthorizationStatus, enabled: Bool) {
    lock.withLock { requestOutcome = .grant(status, enabled) }
  }

  func denyOnRequest() {
    lock.withLock { requestOutcome = .deny }
  }

  func snapshot() async -> NotificationPermissionSnapshot {
    lock.withLock {
      NotificationPermissionSnapshot(authorizationStatus: status, notificationsEnabled: enabled)
    }
  }

  func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
    lock.withLock {
      switch requestOutcome {
      case .unchanged:
        return enabled
      case .grant(let status, let enabled):
        self.status = status
        self.enabled = enabled
        return true
      case .deny:
        status = .denied
        enabled = false
        return false
      }
    }
  }
}

private final class PermissionRecordingTransport: HttpTransport, @unchecked Sendable {
  private let lock = NSLock()
  private(set) var requests: [HttpRequest] = []
  var nextResponse: HttpResponse?

  func clearRequests() {
    lock.withLock { requests.removeAll() }
  }

  func execute(_ request: HttpRequest) async throws -> HttpResponse {
    if request.method == "GET", request.path.hasSuffix("/in-app-messages") {
      return HttpResponse(statusCode: 200, body: Data(#"{"messages":[]}"#.utf8))
    }
    return lock.withLock {
      requests.append(request)
      guard let nextResponse else { fatalError("No response configured") }
      return nextResponse
    }
  }
}

private struct PermissionFakeTokenProvider: TokenProvider {
  let token: String
  func currentToken() async throws -> String { token }
}

private extension Array {
  func single() -> Element {
    precondition(count == 1)
    return self[0]
  }
}
