import Foundation
import Testing
@testable import ComRaid

/// Seam: the generic Live activity (`ComRaid.startActivity` / `updateActivity`). ActivityKit cannot
/// start an activity in a test, so a fake controller stands in for it and a fake handle gives the
/// tracker an update token. The real `Activity.request` is covered by the device build.

private final class FakeHandle: LiveActivityHandle, @unchecked Sendable {
  let tokens: AsyncStream<Data>
  private let tokenContinuation: AsyncStream<Data>.Continuation
  let states: AsyncStream<LiveActivityState>
  private let stateContinuation: AsyncStream<LiveActivityState>.Continuation

  init() {
    (tokens, tokenContinuation) = AsyncStream<Data>.makeStream()
    (states, stateContinuation) = AsyncStream<LiveActivityState>.makeStream()
  }

  func tokenUpdates() -> AsyncStream<Data> { tokens }
  func stateUpdates() -> AsyncStream<LiveActivityState> { states }
  func end() async {}
  func emitToken(_ bytes: [UInt8]) { tokenContinuation.yield(Data(bytes)) }
  func finish() {
    tokenContinuation.finish()
    stateContinuation.finish()
  }
}

private final class FakeGenericActivities: GenericActivityControlling, @unchecked Sendable {
  struct Started: Equatable {
    var id: String
    var type: String
    var attributes: ComRaidJSONObject
    var content: ComRaidJSONObject
    var staleDate: Date?
  }

  private let lock = NSLock()
  private var _started: [Started] = []
  private var _updates: [(String, ComRaidJSONObject)] = []
  var enabled = true
  var handle = FakeHandle()
  var alreadyRunning: [RunningGenericActivity] = []
  var started: [Started] { lock.withLock { _started } }
  var updates: [(String, ComRaidJSONObject)] { lock.withLock { _updates } }

  var areActivitiesEnabled: Bool { enabled }

  func start(
    id: String, type: String, attributes: ComRaidJSONObject, content: ComRaidJSONObject, staleDate: Date?
  ) async throws -> any LiveActivityHandle {
    guard enabled else { throw ComRaidActivityError.disabled }
    lock.withLock { _started.append(.init(id: id, type: type, attributes: attributes, content: content, staleDate: staleDate)) }
    return handle
  }

  func update(id: String, content: ComRaidJSONObject, staleDate: Date?) async throws {
    guard lock.withLock({ _started.contains { $0.id == id } }) else { throw ComRaidActivityError.notRunning(id: id) }
    lock.withLock { _updates.append((id, content)) }
  }

  func running() async -> [RunningGenericActivity] { alreadyRunning }
}

private final class RecordingTransport: HttpTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var recorded: [HttpRequest] = []
  var requests: [HttpRequest] { lock.withLock { recorded } }

  func execute(_ request: HttpRequest) async throws -> HttpResponse {
    lock.withLock { recorded.append(request) }
    return HttpResponse(statusCode: request.path.hasSuffix("/ended") ? 204 : 200, body: Data("{}".utf8))
  }
}

private struct FakeTokenProvider: TokenProvider {
  func currentToken() async throws -> String { "apns-token" }
}

private struct Harness {
  let comraid: ComRaid
  let transport: RecordingTransport
  let activities: FakeGenericActivities

  static func make(activities: FakeGenericActivities = FakeGenericActivities()) async throws -> Harness {
    let comraid = ComRaid.isolatedForTests()
    let transport = RecordingTransport()
    let store = InMemorySubscriptionStore()
    store.save(subscriptionId: "sub-1", credential: "cred-1")
    store.setExternalUserId("user_123")
    try await comraid.configureForTests(
      .init(appId: "cr_app_test", apnsEnvironment: .sandbox),
      transport: transport,
      tokenProvider: FakeTokenProvider(),
      subscriptionStore: store,
      genericActivities: activities
    )
    return Harness(comraid: comraid, transport: transport, activities: activities)
  }
}

// MARK: - JSON values keep their types

@Test func jsonValuesKeepTheirTypes() throws {
  let json = #"{"status":"on_the_way","eta_minutes":7,"progress":62.5,"urgent":true,"items":[1,"a"],"driver":{"name":"Sam"},"note":null}"#
  let object = try JSONDecoder().decode(ComRaidJSONObject.self, from: Data(json.utf8))

  #expect(object.string("status") == "on_the_way")
  #expect(object.int("eta_minutes") == 7)
  #expect(object.double("progress") == 62.5)
  #expect(object.bool("urgent") == true)
  #expect(object.array("items")?.count == 2)
  #expect(object.object("driver")?.string("name") == "Sam")
  #expect(object["note"]?.isNull == true)
}

@Test func aNumberIsNotABooleanAndAWholeNumberCheckIsHonest() throws {
  let object = try JSONDecoder().decode(ComRaidJSONObject.self, from: Data(#"{"a":1,"b":7.5,"c":true}"#.utf8))

  #expect(object.bool("a") == nil)
  #expect(object.int("b") == nil) // 7.5 is not silently 7
  #expect(object.double("b") == 7.5)
  #expect(object.int("c") == nil)
  #expect(object.bool("c") == true)
}

@Test func aWrongTypeOrMissingKeyIsNil() throws {
  let object: ComRaidJSONObject = ["status": .string("x")]

  #expect(object.int("status") == nil)
  #expect(object.string("missing") == nil)
}

@Test func foundationObjectsConvert() throws {
  let dictionary: NSDictionary = ["title": "Order", "count": 3, "urgent": true, "nested": ["k": "v"]]
  let object = try ComRaidJSONObject(jsonObject: dictionary)

  #expect(object.string("title") == "Order")
  #expect(object.int("count") == 3)
  #expect(object.bool("urgent") == true)
  #expect(object.object("nested")?.string("k") == "v")
  #expect(throws: ComRaidActivityError.self) { try ComRaidJSONObject(jsonObject: "not an object") }
}

#if canImport(ActivityKit)
@available(iOS 16.2, *)
@Test func theContentStateIsFlatOnTheWire() throws {
  // A server sends `{"status": ...}`, not `{"data": {"status": ...}}`.
  let state = try JSONDecoder().decode(
    ComRaidActivityAttributes.ContentState.self, from: Data(#"{"status":"delivered","eta_minutes":0}"#.utf8))
  #expect(state.data.string("status") == "delivered")
  #expect(state.data.int("eta_minutes") == 0)

  let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any]
  #expect(encoded?["status"] as? String == "delivered")
  #expect(encoded?["data"] == nil)
}
#endif

// MARK: - Starting

@Test func startingTracksTheActivityAndSendsItsUpdateToken() async throws {
  let h = try await Harness.make()

  let started = try await h.comraid.startActivity(
    id: "order_8392", type: "delivery",
    attributes: ["orderNumber": .string("8392")],
    content: ["status": .string("preparing"), "progress": .number(10)])
  h.activities.handle.emitToken([0xAB, 0x01])
  h.activities.handle.finish()
  await h.comraid.settleActivitiesForTests()

  #expect(started == ComRaidTrackedActivity(id: "order_8392", type: "delivery"))
  #expect(h.activities.started.first?.content.int("progress") == 10)
  #expect(h.activities.started.first?.attributes.string("orderNumber") == "8392")
  let request = try #require(h.transport.requests.first { $0.path.contains("/activities/") })
  #expect(request.path == "/mobile/subscriptions/sub-1/activities/order_8392/token")
  let body = try JSONSerialization.jsonObject(with: #require(request.body)) as? [String: Any]
  #expect(body?["update_token"] as? String == "ab01")
  #expect(body?["activity_type"] as? String == "delivery")
}

@Test func startingARunningIdReturnsItWithoutStartingAnother() async throws {
  let h = try await Harness.make()

  _ = try await h.comraid.startActivity(id: "order_1", type: "delivery", content: ["status": .string("a")])
  let again = try await h.comraid.startActivity(id: "order_1", type: "delivery", content: ["status": .string("b")])

  #expect(again.id == "order_1")
  #expect(h.activities.started.count == 1)
}

@Test func theStaleDateIsPassedOn() async throws {
  let h = try await Harness.make()
  let stale = Date(timeIntervalSince1970: 2_000_000_000)

  _ = try await h.comraid.startActivity(id: "a", type: "t", content: [:], staleDate: stale)

  #expect(h.activities.started.first?.staleDate == stale)
}

@Test func badInputIsAnErrorNotASilentNothing() async throws {
  let h = try await Harness.make()

  await #expect(throws: ComRaidActivityError.invalidActivityId) {
    try await h.comraid.startActivity(id: "", type: "t", content: [:])
  }
  await #expect(throws: ComRaidActivityError.invalidActivityId) {
    try await h.comraid.startActivity(id: "has space", type: "t", content: [:])
  }
  await #expect(throws: ComRaidActivityError.invalidActivityId) {
    try await h.comraid.startActivity(id: String(repeating: "a", count: 129), type: "t", content: [:])
  }
  await #expect(throws: ComRaidActivityError.invalidActivityType) {
    try await h.comraid.startActivity(id: "ok", type: String(repeating: "t", count: 65), content: [:])
  }
  await #expect(throws: ComRaidActivityError.invalidActivityType) {
    try await h.comraid.startActivity(id: "ok", type: "", content: [:])
  }
  #expect(h.activities.started.isEmpty)
}

@Test func theIdRuleMatchesTheServer() async throws {
  let h = try await Harness.make()

  _ = try await h.comraid.startActivity(id: "Order_8392.k2x9:a-b", type: "delivery", content: [:])
  _ = try await h.comraid.startActivity(id: String(repeating: "a", count: 128), type: String(repeating: "t", count: 64), content: [:])

  #expect(h.activities.started.count == 2)
}

@Test func tooMuchDataIsRejectedBeforeApplesLimit() async throws {
  let h = try await Harness.make()
  let big: ComRaidJSONObject = ["blob": .string(String(repeating: "x", count: 5000))]

  await #expect(throws: ComRaidActivityError.self) {
    try await h.comraid.startActivity(id: "big", type: "t", content: big)
  }
  #expect(h.activities.started.isEmpty)
}

@Test func turnedOffLiveActivitiesSaySoAndNothingIsTracked() async throws {
  let activities = FakeGenericActivities()
  activities.enabled = false
  let h = try await Harness.make(activities: activities)

  await #expect(throws: ComRaidActivityError.disabled) {
    try await h.comraid.startActivity(id: "a", type: "t", content: [:])
  }
  #expect(await h.comraid.trackedActivities().isEmpty)
}

@Test func startingBeforeConfigureFails() async throws {
  let comraid = ComRaid.isolatedForTests()

  await #expect(throws: (any Error).self) {
    try await comraid.startActivity(id: "a", type: "t", content: [:])
  }
}

// MARK: - Updating from the app

@Test func updatingARunningActivityChangesItOnTheDevice() async throws {
  let h = try await Harness.make()
  _ = try await h.comraid.startActivity(id: "order_1", type: "delivery", content: ["status": .string("a")])

  try await h.comraid.updateActivity(id: "order_1", content: ["status": .string("on_the_way")])

  #expect(h.activities.updates.first?.0 == "order_1")
  #expect(h.activities.updates.first?.1.string("status") == "on_the_way")
}

@Test func updatingAnUnknownActivityIsAnError() async throws {
  let h = try await Harness.make()

  await #expect(throws: ComRaidActivityError.notRunning(id: "nope")) {
    try await h.comraid.updateActivity(id: "nope", content: [:])
  }
}

// MARK: - Re-attaching and capabilities

@Test func activitiesThatOutlivedTheAppAreTrackedAgainOnConfigure() async throws {
  let activities = FakeGenericActivities()
  activities.alreadyRunning = [RunningGenericActivity(id: "order_9", type: "delivery", handle: activities.handle)]

  let h = try await Harness.make(activities: activities)
  await h.comraid.attachRunningGenericActivities() // the same call configure makes, awaited

  #expect(await h.comraid.trackedActivities().contains(ComRaidTrackedActivity(id: "order_9", type: "delivery")))
}

@Test func theCapabilityFlagFollowsThePersonsSetting() async throws {
  let on = try await Harness.make()
  #expect(await on.comraid.areLiveActivitiesEnabled == true)

  let activities = FakeGenericActivities()
  activities.enabled = false
  let off = try await Harness.make(activities: activities)
  #expect(await off.comraid.areLiveActivitiesEnabled == false)
}
