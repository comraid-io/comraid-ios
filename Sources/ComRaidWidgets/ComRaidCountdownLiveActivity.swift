#if canImport(ActivityKit) && canImport(WidgetKit) && canImport(SwiftUI)
import ActivityKit
import ComRaid
import SwiftUI
import WidgetKit

/// Draws the countdown of a timer started with `showCountdown`, on the lock screen and in the
/// Dynamic Island. Add it to your Widget Extension's bundle:
///
/// ```swift
/// @main
/// struct MyWidgets: WidgetBundle {
///   var body: some Widget {
///     ComRaidCountdownLiveActivity()
///   }
/// }
/// ```
///
/// Your app also needs `NSSupportsLiveActivities` set to YES in its Info.plist.
@available(iOS 16.2, *)
public struct ComRaidCountdownLiveActivity: Widget {
  public init() {}

  public var body: some WidgetConfiguration {
    ActivityConfiguration(for: ComRaidCountdownAttributes.self) { context in
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(context.attributes.title).font(.headline)
          Text(context.attributes.body).font(.subheadline).foregroundStyle(.secondary)
        }
        Spacer(minLength: 8)
        ComRaidCountdownText(
          endDate: context.state.endDate, isStale: context.isStale, restsAtZero: context.attributes.restsAtZero)
          .font(.title.monospacedDigit())
      }
      .padding()
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Text(context.attributes.title).font(.headline)
        }
        DynamicIslandExpandedRegion(.trailing) {
          ComRaidCountdownText(
          endDate: context.state.endDate, isStale: context.isStale, restsAtZero: context.attributes.restsAtZero)
            .font(.title2.monospacedDigit())
        }
        DynamicIslandExpandedRegion(.bottom) {
          Text(context.attributes.body).font(.subheadline).foregroundStyle(.secondary)
        }
      } compactLeading: {
        Image(systemName: "timer")
      } compactTrailing: {
        ComRaidCountdownText(
          endDate: context.state.endDate, isStale: context.isStale, restsAtZero: context.attributes.restsAtZero)
          .frame(maxWidth: 56)
          .monospacedDigit()
      } minimal: {
        Image(systemName: "timer")
      }
    }
  }
}

/// A ticking countdown. At zero it reads "Time's up", or rests at 00:00 for the right-side style.
@available(iOS 16.2, *)
struct ComRaidCountdownText: View {
  let endDate: Date
  let isStale: Bool
  let restsAtZero: Bool

  var body: some View {
    if isStale || endDate <= Date() {
      Text(restsAtZero ? "00:00" : "Time's up")
    } else {
      Text(timerInterval: Date()...endDate, countsDown: true)
        .multilineTextAlignment(.trailing)
    }
  }
}
#endif
