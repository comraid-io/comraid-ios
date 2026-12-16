#if canImport(ActivityKit) && canImport(WidgetKit) && canImport(SwiftUI)
import ActivityKit
import ComRaid
import SwiftUI
import WidgetKit

/// A ready layout for `ComRaidActivityAttributes`, the generic Live activity. Add it to your Widget
/// Extension's bundle:
///
/// ```swift
/// @main
/// struct MyWidgets: WidgetBundle {
///   var body: some Widget {
///     ComRaidGenericLiveActivity()
///   }
/// }
/// ```
///
/// It reads these keys, from the content state first and then from the attributes, so your server
/// can restyle an activity without an app release:
///
/// | Key | Type | Used for |
/// |---|---|---|
/// | `title` | string | the headline |
/// | `body` | string | the line under it |
/// | `status` | string | a short label on the right |
/// | `progress` | number 0-100 | a progress bar |
/// | `icon` | string | an SF Symbol name |
/// | `color` | string | an accent color, `#RRGGBB` |
/// | `background` | string | the Lock Screen background, `#RRGGBB` or `#RRGGBBAA` |
///
/// For your own layout, draw `ActivityConfiguration(for: ComRaidActivityAttributes.self)` yourself.
@available(iOS 16.2, *)
public struct ComRaidGenericLiveActivity: Widget {
  public init() {}

  public var body: some WidgetConfiguration {
    ActivityConfiguration(for: ComRaidActivityAttributes.self) { context in
      let look = ComRaidGenericLook(context: context)
      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .center, spacing: 12) {
          Image(systemName: look.icon).font(.title2).foregroundStyle(look.accent)
          VStack(alignment: .leading, spacing: 2) {
            Text(look.title).font(.headline)
            if !look.body.isEmpty { Text(look.body).font(.subheadline).foregroundStyle(.secondary) }
          }
          Spacer(minLength: 8)
          if !look.status.isEmpty { Text(look.status).font(.caption).foregroundStyle(.secondary) }
        }
        if let progress = look.progress {
          ProgressView(value: progress).tint(look.accent)
        }
      }
      .padding()
      .modifier(ComRaidBackgroundTint(color: look.background))
    } dynamicIsland: { context in
      let look = ComRaidGenericLook(context: context)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Image(systemName: look.icon).foregroundStyle(look.accent)
        }
        DynamicIslandExpandedRegion(.center) {
          Text(look.title).font(.headline)
        }
        DynamicIslandExpandedRegion(.trailing) {
          Text(look.status).font(.caption)
        }
        DynamicIslandExpandedRegion(.bottom) {
          VStack(alignment: .leading, spacing: 4) {
            if !look.body.isEmpty { Text(look.body).font(.subheadline) }
            if let progress = look.progress { ProgressView(value: progress).tint(look.accent) }
          }
        }
      } compactLeading: {
        Image(systemName: look.icon).foregroundStyle(look.accent)
      } compactTrailing: {
        Text(look.compactTrailing).font(.caption2.monospacedDigit())
      } minimal: {
        Image(systemName: look.icon).foregroundStyle(look.accent)
      }
      .keylineTint(look.accent)
    }
  }
}

/// What a layout needs, read from the content state and the attributes.
@available(iOS 16.2, *)
struct ComRaidGenericLook {
  let title: String
  let body: String
  let status: String
  /// 0 to 1, or nil when the activity has no progress.
  let progress: Double?
  let icon: String
  let accent: Color
  let background: Color?

  init(context: ActivityViewContext<ComRaidActivityAttributes>) {
    let state = context.state.data
    let fixed = context.attributes.data
    func text(_ key: String) -> String? { state.string(key) ?? fixed.string(key) }
    title = text("title") ?? context.attributes.type
    body = text("body") ?? ""
    status = text("status") ?? ""
    let percent = state.double("progress") ?? fixed.double("progress")
    progress = percent.map { min(max($0, 0), 100) / 100 }
    icon = text("icon") ?? "bell.fill"
    accent = text("color").flatMap(Color.init(comraidHex:)) ?? .accentColor
    background = text("background").flatMap(Color.init(comraidHex:))
  }

  var compactTrailing: String {
    if let progress { return "\(Int((progress * 100).rounded()))%" }
    return String(status.prefix(6))
  }
}

/// Applies the Lock Screen background only when there is one: a nil tint has been unreliable.
@available(iOS 16.2, *)
struct ComRaidBackgroundTint: ViewModifier {
  let color: Color?

  func body(content: Content) -> some View {
    if let color {
      content.activityBackgroundTint(color).activitySystemActionForegroundColor(.white)
    } else {
      content
    }
  }
}

extension Color {
  /// `#RRGGBB` or `#RRGGBBAA` (the `#` is optional). Nil when it is not a color.
  init?(comraidHex hex: String) {
    var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.hasPrefix("#") { text.removeFirst() }
    guard text.count == 6 || text.count == 8, let value = UInt64(text, radix: 16) else { return nil }
    let hasAlpha = text.count == 8
    let red = Double((value >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
    let green = Double((value >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
    let blue = Double((value >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
    let alpha = hasAlpha ? Double(value & 0xFF) / 255 : 1
    self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
  }
}
#endif
