import Foundation

/// Builds an ACK queue from persisted SDK config so notification handlers /
/// the Notification Service Extension can enqueue/flush without a foreground
/// `ComRaid.configure` in this process (no `BGTaskScheduler`).
///
/// When the host configures with `storageSuiteName` (App Group), pass the same
/// suite here so the extension can read config and the durable ACK queue.
enum BackgroundAckHelpers {
  static func makeQueue(
    storageSuiteName: String? = nil,
    configStore: SdkConfigStore? = nil,
    ackStore: (any AckQueueStore)? = nil,
    transport: (any HttpTransport)? = nil
  ) -> AckQueue? {
    let resolvedConfigStore = configStore ?? SdkConfigStore(suiteName: storageSuiteName)
    guard let config = resolvedConfigStore.load() else { return nil }
    let suite = config.storageSuiteName ?? storageSuiteName
    let store = ackStore ?? UserDefaultsAckQueueStore(suiteName: suite)
    let http = transport ?? URLSessionHttpTransport(apiBaseURL: config.apiBaseURL)
    return AckQueue(apiBaseURL: config.apiBaseURL, store: store, transport: http)
  }

  /// Drain the durable ACK queue (NSE and other extension entry points).
  static func flushQueued(
    storageSuiteName: String? = nil,
    configStore: SdkConfigStore? = nil,
    ackStore: (any AckQueueStore)? = nil,
    transport: (any HttpTransport)? = nil
  ) async {
    guard let queue = makeQueue(
      storageSuiteName: storageSuiteName,
      configStore: configStore,
      ackStore: ackStore,
      transport: transport
    ) else {
      return
    }
    await queue.flush()
  }

  /// Enqueue delivered ACK and flush immediately (queue persists on failure).
  static func acknowledgeDelivered(
    data: [String: String],
    storageSuiteName: String? = nil,
    configStore: SdkConfigStore? = nil,
    ackStore: (any AckQueueStore)? = nil,
    transport: (any HttpTransport)? = nil,
    flushTimeout: TimeInterval? = nil
  ) async {
    guard let queue = makeQueue(
      storageSuiteName: storageSuiteName,
      configStore: configStore,
      ackStore: ackStore,
      transport: transport
    ) else {
      return
    }
    // Enqueue is durable first; a flush that does not finish in time leaves the ACK queued.
    _ = await queue.enqueueFromPayload(kind: .delivered, data: data)
    guard let flushTimeout else {
      await queue.flush()
      return
    }
    await runWithTimeout(flushTimeout) { await queue.flush() }
  }

  /// Waits for `work` up to `timeout` seconds, then returns and cancels it (never waits for a
  /// non-cooperative `work` to finish).
  static func runWithTimeout(
    _ timeout: TimeInterval,
    _ work: @escaping @Sendable () async -> Void
  ) async {
    let gate = OnceGate()
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      gate.set(continuation)
      let worker = Task {
        await work()
        gate.fire()
      }
      Task {
        try? await Task.sleep(nanoseconds: UInt64(max(0, timeout) * 1_000_000_000))
        worker.cancel()
        gate.fire()
      }
    }
  }

  private final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var fired = false

    func set(_ c: CheckedContinuation<Void, Never>) {
      lock.lock()
      defer { lock.unlock() }
      continuation = c
    }

    func fire() {
      lock.lock()
      let c = fired ? nil : continuation
      fired = true
      continuation = nil
      lock.unlock()
      c?.resume()
    }
  }

  /// Handle an incoming remote notification: enqueue delivered ACK and register actions.
  static func handleReceived(
    data: [String: String],
    storageSuiteName: String? = nil
  ) async {
    await RemoteNotificationDisplay.registerCategories(from: data)
    await acknowledgeDelivered(data: data, storageSuiteName: storageSuiteName)
  }

  /// Handle notification open / action: enqueue opened ACK.
  static func handleOpened(
    data: [String: String],
    actionId: String? = nil,
    storageSuiteName: String? = nil
  ) async {
    guard let queue = makeQueue(storageSuiteName: storageSuiteName) else { return }
    _ = await queue.enqueueFromPayload(kind: .opened, data: data, actionId: actionId)
    await queue.flush()
  }
}
