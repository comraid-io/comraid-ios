import ComRaidWidgets
import SwiftUI
import WidgetKit

/// The Widget Extension that draws a ComRaid countdown timer as a Live Activity.
@main
struct CountdownWidgetBundle: WidgetBundle {
  var body: some Widget {
    ComRaidCountdownLiveActivity()
  }
}
