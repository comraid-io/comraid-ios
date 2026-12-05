import Testing
@testable import ComRaid

extension ComRaid {
  /// Use this instead of `ComRaid()` in tests: `resetForTests` clears the listener hub, which would
  /// otherwise wipe the listeners of tests running in parallel.
  static func isolatedForTests() -> ComRaid {
    ComRaid(receiveHub: RemoteReceiveHub())
  }
}

/// Every test that drives `ComRaid.shared` or `ComRaidObjCBridge.shared` (the bridge is bound to the
/// shared SDK) belongs in an extension of this suite. Those are process-wide singletons that each test
/// resets and reconfigures, so these tests must run one at a time.
@Suite(.serialized)
struct SharedSDKTests {}
