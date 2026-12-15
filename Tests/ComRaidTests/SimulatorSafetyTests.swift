import Foundation
import Security
import Testing
@testable import ComRaid

// MARK: - Emulator marking

@Test func emulatorDecisionIsFalseOnRealDevice() {
  #expect(isEmulatorEnvironment(isSimulatorBuild: false, isiOSAppOnMac: false, isMacCatalystApp: false) == false)
}

@Test func emulatorDecisionIsTrueForSimulatorMacOrCatalyst() {
  #expect(isEmulatorEnvironment(isSimulatorBuild: true, isiOSAppOnMac: false, isMacCatalystApp: false))
  #expect(isEmulatorEnvironment(isSimulatorBuild: false, isiOSAppOnMac: true, isMacCatalystApp: false))
  #expect(isEmulatorEnvironment(isSimulatorBuild: false, isiOSAppOnMac: false, isMacCatalystApp: true))
}

@Test func registerSendsIsEmulatorOnlyWhenMarked() async throws {
  for marked in [true, false] {
    let transport = SafetyTransport()
    transport.nextResponse = HttpResponse(
      statusCode: 201,
      body: Data(#"{"subscription_id":"s","subscription_credential":"c","channel":"push","anonymous":true,"platform":"ios","provider":"apns"}"#.utf8)
    )
    let comraid = ComRaid.isolatedForTests()
    try await comraid.configureForTests(
      .init(appId: "cr_app_test", apnsEnvironment: .sandbox),
      transport: transport,
      tokenProvider: StoredAPNsTokenProvider(),
      subscriptionStore: InMemorySubscriptionStore(),
      deviceInfoProvider: { DeviceProperties(model: "arm64", os: "iOS", isEmulator: marked ? true : nil) }
    )
    await comraid.setAPNsDeviceToken(Data([0x01]))
    try await comraid.register()
    let body = try JSONSerialization.jsonObject(with: #require(transport.requests.first?.body)) as! [String: Any]
    let device = body["device"] as! [String: Any]
    if marked {
      #expect(device["is_emulator"] as? Bool == true)
    } else {
      #expect(device["is_emulator"] == nil)
    }
    #expect(device["model"] as? String == "arm64")
  }
}

// MARK: - Push registration failure

// If the failure were not delivered at once, `register` would wait out its 60 s timeout and throw
// `tokenTimeout`, which this test does not catch, so it fails. A wall-clock bound would only measure
// how busy the machine is.
@Test func failureWhileWaitingThrowsImmediately() async throws {
  let apns = StoredAPNsTokenProvider()
  let comraid = ComRaid.isolatedForTests()
  try await comraid.configureForTests(
    .init(appId: "cr_app_test", apnsEnvironment: .sandbox),
    transport: SafetyTransport(),
    tokenProvider: apns,
    subscriptionStore: InMemorySubscriptionStore()
  )
  let task = Task { try await comraid.register(tokenWaitTimeout: 60) }
  try await Task.sleep(nanoseconds: 50_000_000)
  await comraid.didFailToRegisterForRemoteNotifications(NSError(domain: "t", code: 3000))
  do {
    try await task.value
    Issue.record("expected failure")
  } catch ComRaidError.apiError(let message) {
    #expect(message.contains("aps-environment"))
    #expect(message.contains("Simulator"))
    #expect(message.contains("network"))
  }
}

@Test func failureBeforeAnyoneWaitsFailsNextWaiterOnce() async throws {
  let apns = StoredAPNsTokenProvider()
  await apns.failRegistration(.apiError("boom"))
  await #expect(throws: ComRaidError.apiError("boom")) {
    try await apns.waitForToken(timeout: 5)
  }
  await #expect(throws: ComRaidError.tokenTimeout) {
    try await apns.waitForToken(timeout: 0.05)
  }
}

@Test func normalTokenStillWorksAfterFailure() async throws {
  let apns = StoredAPNsTokenProvider()
  await apns.failRegistration(.apiError("boom"))
  await apns.setDeviceToken(Data([0xAB]))
  #expect(try await apns.waitForToken(timeout: 0.05) == "ab")
}

@Test func tokenTimeoutMessageNamesCausesAndForwardingStep() {
  let message = ComRaidError.tokenTimeout.asNSError().localizedDescription
  #expect(message.contains("setAPNsDeviceToken"))
  #expect(message.contains("aps-environment"))
  #expect(message.contains("Simulator"))
  #expect(message.contains("network"))
}

// MARK: - Keychain write status

private final class FakeKeychain: KeychainOperations, @unchecked Sendable {
  private let lock = NSLock()
  var items: [String: Data] = [:]
  var addStatus: OSStatus?
  var updateCalls = 0

  private func account(_ query: CFDictionary) -> String {
    ((query as NSDictionary)[kSecAttrAccount as String] as? String) ?? ""
  }

  func add(_ attributes: CFDictionary) -> OSStatus {
    lock.withLock {
      if let addStatus { return addStatus }
      let key = account(attributes)
      if items[key] != nil { return errSecDuplicateItem }
      items[key] = (attributes as NSDictionary)[kSecValueData as String] as? Data
      return errSecSuccess
    }
  }

  func update(_ query: CFDictionary, _ attributes: CFDictionary) -> OSStatus {
    lock.withLock {
      updateCalls += 1
      items[account(query)] = (attributes as NSDictionary)[kSecValueData as String] as? Data
      return errSecSuccess
    }
  }

  func copyMatching(_ query: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
    lock.withLock {
      guard let data = items[account(query)] else { return errSecItemNotFound }
      result?.pointee = data as CFData
      return errSecSuccess
    }
  }

  func delete(_ query: CFDictionary) -> OSStatus {
    lock.withLock {
      items[account(query)] = nil
      return errSecSuccess
    }
  }
}

@Test func keychainDuplicateItemIsUpdatedInPlace() {
  let keychain = FakeKeychain()
  let store = KeychainSubscriptionStore(suiteName: "t1", keychain: keychain)
  store.save(subscriptionId: "a", credential: "c1")
  // Simulate a stale item the store does not know about by writing again.
  store.save(subscriptionId: "b", credential: "c2")
  #expect(store.subscriptionId == "b")
  #expect(store.credential == "c2")
  #expect(keychain.updateCalls >= 2)
}

@Test func keychainFailureKeepsValueInMemory() {
  let keychain = FakeKeychain()
  keychain.addStatus = errSecMissingEntitlement
  let store = KeychainSubscriptionStore(suiteName: "t2", keychain: keychain)
  store.save(subscriptionId: "mem", credential: "secret")
  #expect(store.subscriptionId == "mem")
  #expect(store.credential == "secret")
  store.clear()
  #expect(store.subscriptionId == nil)
}

@Test func keychainReadReturnsNilOnError() {
  let store = KeychainSubscriptionStore(suiteName: "t3", keychain: FakeKeychain())
  #expect(store.subscriptionId == nil)
}

private final class SafetyTransport: HttpTransport, @unchecked Sendable {
  private let lock = NSLock()
  private(set) var requests: [HttpRequest] = []
  var nextResponse: HttpResponse?

  func execute(_ request: HttpRequest) async throws -> HttpResponse {
    if request.method == "GET", request.path.hasSuffix("/in-app-messages") {
      return HttpResponse(statusCode: 200, body: Data(#"{"messages":[]}"#.utf8))
    }
    return lock.withLock {
      requests.append(request)
      return nextResponse ?? HttpResponse(statusCode: 200, body: Data("{}".utf8))
    }
  }
}
