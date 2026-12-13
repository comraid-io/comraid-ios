import Foundation

#if canImport(ActivityKit)
import ActivityKit
#endif

/// Sends Apple's push-to-start token to ComRaid, so a push with a countdown can start the
/// countdown Live Activity on this device (iOS 17.2 and later). Without a token, or when the app
/// has no widget, the push is an ordinary alert.
///
/// The token belongs to the install, so it is sent as soon as the SDK has a Subscription, with no
/// login needed. Only the newest token for the current Subscription is sent; a failed send waits
/// for the next flush.
actor StartTokenReporter {
  private let api: MobileApiClient
  private let readiness: @Sendable () async -> ActivityReadiness?
  private var latest: String?
  private var sentKey: String?
  private var observer: Task<Void, Never>?

  init(api: MobileApiClient, readiness: @escaping @Sendable () async -> ActivityReadiness?) {
    self.api = api
    self.readiness = readiness
  }

  /// Start listening for Apple's push-to-start token. Does nothing before iOS 17.2.
  func startObserving() {
    #if canImport(ActivityKit)
    guard observer == nil else { return }
    if #available(iOS 17.2, *) {
      observer = Task { [weak self] in
        for await data in Activity<ComRaidCountdownAttributes>.pushToStartTokenUpdates {
          await self?.tokenArrived(data.map { String(format: "%02x", $0) }.joined())
        }
      }
    }
    #endif
  }

  func tokenArrived(_ token: String) async {
    latest = token
    await flush()
  }

  /// Send the newest token if it has not been sent for the current Subscription.
  func flush() async {
    guard let token = latest, let ready = await readiness() else { return }
    let key = "\(ready.subscriptionId):\(token)"
    guard key != sentKey else { return }
    do {
      try await api.registerLiveActivityStartToken(
        subscriptionId: ready.subscriptionId,
        credential: ready.credential,
        startToken: token
      )
      sentKey = key
    } catch {
      // Kept for the next flush (foreground, register, login).
    }
  }

  func cancel() {
    observer?.cancel()
    observer = nil
  }
}
