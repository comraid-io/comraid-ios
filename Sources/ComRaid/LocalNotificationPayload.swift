import Foundation

/// Maps a Local notification onto the reserved `cr_*` keys the open pipeline already reads.
enum LocalNotificationPayload {
  static func userInfo(_ notification: ComRaidNotification) -> [String: String] {
    var info = notification.userInfo.filter { key, _ in
      key != "cr_delivery_id" && key != "cr_attribution_token"
    }
    info[PushPayload.sdkCreatedKey] = "true"
    info["cr_title"] = notification.title
    info["cr_body"] = notification.body
    if let subtitle = notification.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines),
       !subtitle.isEmpty {
      info["cr_subtitle"] = subtitle
    }
    if let sound = notification.sound?.trimmingCharacters(in: .whitespacesAndNewlines), !sound.isEmpty {
      info["cr_sound"] = sound
    }
    if let actions = encodedActions(notification.actions) {
      info["cr_actions"] = actions
    }
    return info
  }

  static func encodedActions(_ actions: [ComRaidNotificationAction]) -> String? {
    guard !actions.isEmpty else { return nil }
    let array: [[String: String]] = actions.map { action in
      var obj = ["id": action.id, "text": action.text]
      if let icon = action.icon?.trimmingCharacters(in: .whitespacesAndNewlines), !icon.isEmpty {
        obj["icon"] = icon
      }
      return obj
    }
    guard JSONSerialization.isValidJSONObject(array),
          let data = try? JSONSerialization.data(withJSONObject: array),
          let string = String(data: data, encoding: .utf8) else {
      return nil
    }
    return string
  }
}
