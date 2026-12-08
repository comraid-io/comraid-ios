import ComRaid
import SwiftUI

struct ContentView: View {
  @ObservedObject var model: AppModel
  @Environment(\.scenePhase) private var scenePhase
  @State private var externalUserId = "user_123"
  @State private var jwt = ""

  var body: some View {
    NavigationView {
      List {
        Section("Setup") {
          row("App ID", LocalConfig.appId.isEmpty ? "not set" : LocalConfig.appId)
          row("API", LocalConfig.apiBaseURL.absoluteString)
          row("Permission", model.permission)
          Button("Request permission") { Task { await model.requestPermission() } }
          Button("Register") { model.registerForRemoteNotifications() }
        }
        Section("Identity") {
          TextField("External user ID", text: $externalUserId)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          TextField("JWT (only with Identity verification)", text: $jwt)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          Button("Login") { Task { await model.login(externalUserId: externalUserId, jwt: jwt) } }
          Button("Logout") { Task { await model.logout() } }
          Button("Opt out of push") { Task { await model.optOut() } }
          Button("Opt in to push") { Task { await model.optIn() } }
        }
        Section {
          Button("Start 2 min countdown timer (Live Activity)") { Task { await model.startCountdownTimer() } }
          Button("Show pinned notification in 5 s") { Task { await model.schedulePinned() } }
          Button("Remove local notifications") { Task { await model.removeLocalNotifications() } }
          TextField("Delivery id of a shown push", text: $model.lastDeliveryId)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          Button("Remove push") { Task { await model.removePush() } }
            .disabled(model.lastDeliveryId.isEmpty)
        } header: {
          Text("Countdown and pinned")
        } footer: {
          Text("Countdown and pinned are Android features. iOS shows an ordinary notification: no ticking countdown, and it can be dismissed.")
        }
        Section("Event log (newest first)") {
          Button("Clear log") { EventLog.clear() }
          ForEach(Array(model.lines.enumerated()), id: \.offset) { _, line in
            Text(line).font(.caption.monospaced()).textSelection(.enabled)
          }
        }
      }
      .navigationTitle("ComRaid Example")
      .navigationBarTitleDisplayMode(.inline)
    }
    .navigationViewStyle(.stack)
    .sheet(isPresented: Binding(get: { model.deepLink != nil }, set: { if !$0 { model.deepLink = nil } })) {
      VStack(spacing: 16) {
        Text("Deep link").font(.headline)
        Text(model.deepLink ?? "").font(.body.monospaced())
        Button("Close") { model.deepLink = nil }
      }
      .padding()
    }
    .onChange(of: scenePhase) { phase in
      guard phase == .active else { return }
      // Picks up lines the extension wrote, and permission changes made in Settings.
      model.reloadLog()
      Task {
        await model.ready()
        await model.refreshPermission()
      }
    }
  }

  private func row(_ title: String, _ value: String) -> some View {
    HStack {
      Text(title)
      Spacer()
      Text(value).foregroundColor(.secondary).font(.footnote)
    }
  }
}
