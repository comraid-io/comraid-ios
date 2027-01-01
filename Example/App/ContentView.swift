import ComRaid
import SwiftUI

/// The same tabs, buttons and wording as the Android example.
struct ContentView: View {
  @ObservedObject var model: AppModel
  @Environment(\.scenePhase) private var scenePhase
  @State private var logExpanded = false

  var body: some View {
    TabView {
      tab("Local", "bell") { LocalTab(model: model) }
      tab("Account", "person") { AccountTab(model: model) }
      tab("Diagnostics", "info.circle") {
        Section("Diagnostics") {
          Text("The iOS SDK has no diagnostics yet. Android has consent, reporting, log level and failure events.")
            .font(.footnote)
        }
      }
    }
    .sheet(isPresented: Binding(get: { model.deepLink != nil }, set: { if !$0 { model.deepLink = nil } })) {
      VStack(spacing: 16) {
        Text("Deep link").font(.headline)
        Text(model.deepLink ?? "").font(.body.monospaced())
        Button("Close") { model.deepLink = nil }
      }
      .padding()
    }
    .alert(model.popup?.title ?? "New message", isPresented: popupShown) {
      Button("Open") { Task { await model.openPopup() } }
      Button("Close", role: .cancel) { model.popup = nil }
    } message: {
      Text(model.popup?.body ?? "")
    }
    .onChange(of: scenePhase) { phase in
      guard phase == .active else { return }
      // Picks up lines the extension wrote, and permission changes made in Settings.
      model.reloadLog()
      Task {
        await model.ready()
        await model.refresh()
      }
    }
  }

  private var popupShown: Binding<Bool> {
    // "Open" still needs the push after the alert has closed, so the buttons clear it.
    Binding(get: { model.popup != nil }, set: { _ in })
  }

  private func tab<Content: View>(_ title: String, _ icon: String, @ViewBuilder content: () -> Content) -> some View {
    List {
      status
      content()
    }
    .safeAreaInset(edge: .bottom) { logPanel }
    .tabItem { Label(title, systemImage: icon) }
  }

  private var status: some View {
    Section("Status") {
      row("SDK configured", model.configured ? "yes" : "no, set COMRAID_APP_ID")
      row("API", LocalConfig.apiBaseURL.absoluteString)
      row("Notifications allowed", model.notificationsEnabled ? "yes" : "no")
      row("Registered", model.registered ? "yes" : "no")
      row("Logged in as", model.userId ?? "nobody")
    }
  }

  private var logPanel: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text("Event log").font(.subheadline.bold())
        Spacer()
        Button("Clear") { EventLog.clear() }
        Button(logExpanded ? "Collapse" : "Expand") { logExpanded.toggle() }
      }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 2) {
          ForEach(Array(model.lines.enumerated()), id: \.offset) { _, line in
            Text(line).font(.caption.monospaced()).textSelection(.enabled)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .frame(height: logExpanded ? 260 : 54)
    }
    .padding(.horizontal)
    .padding(.vertical, 8)
    .background(.thinMaterial)
  }

  private func row(_ title: String, _ value: String) -> some View {
    HStack {
      Text(title)
      Spacer()
      Text(value).foregroundColor(.secondary).font(.footnote)
        .accessibilityIdentifier("\(title) value")
    }
  }
}

private struct LocalTab: View {
  @ObservedObject var model: AppModel
  @State private var seconds: TimeInterval = 120
  @State private var showCountdown = true
  @State private var style = ComRaidCountdownStyle.rightSide
  @State private var minutes = 1

  var body: some View {
    Section {
      Picker("Handler", selection: Binding(
        get: { model.foregroundChoice },
        set: { choice in Task { await model.setForegroundChoice(choice) } }
      )) {
        ForEach(ForegroundChoice.allCases) { Text($0.label).tag($0) }
      }
      Picker("displayForegroundNotifications", selection: Binding(
        get: { model.foregroundSetting },
        set: { setting in Task { await model.setForegroundSetting(setting) } }
      )) {
        ForEach(ForegroundSetting.allCases) { Text($0.label).tag($0) }
      }
    } header: {
      Text("When a push arrives while the app is open")
    } footer: {
      Text("Adding a foreground handler lets the app decide what to show.")
    }
    Section("Local notification") {
      action("Show local notification") { await model.showLocalNotification() }
      action("Show with image and chime") { await model.showImageAndSound() }
    }
    Section {
      action("Show with buttons") { await model.showWithButtons() }
      action("Schedule (10 s)") { await model.scheduleWithButtons() }
      action("Remove") { await model.removeWithButtons() }
    } header: {
      Text("Action buttons")
    } footer: {
      Text("Tap the notification or a button: the event log shows which one.")
    }
    Section {
      action("Show pinned") { await model.showPinned() }
      action("Remove pinned") { await model.removePinned() }
    } header: {
      Text("Pinned notification")
    } footer: {
      Text("iOS has no pinned notifications: it shows an ordinary one that can be cleared.")
    }
    Section {
      Picker("Duration", selection: $seconds) {
        Text("30 s").tag(TimeInterval(30))
        Text("2 min").tag(TimeInterval(120))
        Text("5 min").tag(TimeInterval(300))
      }
      .pickerStyle(.segmented)
      Toggle("Show a Countdown Notification", isOn: $showCountdown)
      if showCountdown {
        Picker("Countdown style", selection: $style) {
          Text("Top").tag(ComRaidCountdownStyle.top)
          Text("Right side").tag(ComRaidCountdownStyle.rightSide)
        }
        .pickerStyle(.segmented)
      }
      action("Start timer") { await model.startTimer(seconds: seconds, showCountdown: showCountdown, style: style) }
      action("Pause") { await model.pauseTimer() }.disabled(model.timerState != .running)
      action("Resume") { await model.resumeTimer() }.disabled(model.timerState != .paused)
      action("Cancel") { await model.cancelTimer() }
        .disabled(model.timerState != .running && model.timerState != .paused)
    } header: {
      Text("Timer: \(model.timerState?.rawValue ?? "not started")")
    } footer: {
      Text("On iOS the countdown is a Live Activity: look at the Lock Screen or the Dynamic Island.")
    }
    Section(model.reminderPending ? "A reminder is waiting" : "Scheduled reminder") {
      Picker("In", selection: $minutes) {
        Text("1 min").tag(1)
        Text("5 min").tag(5)
        Text("15 min").tag(15)
      }
      .pickerStyle(.segmented)
      action("Schedule reminder") { await model.scheduleReminder(minutes: minutes) }
      action("Cancel reminder") { await model.cancelReminder() }.disabled(!model.reminderPending)
    }
    Section("Remove a shown push") {
      TextField("Delivery id", text: $model.lastDeliveryId)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
      action("Remove push") { await model.removePush() }.disabled(model.lastDeliveryId.isEmpty)
    }
  }
}

private struct AccountTab: View {
  @ObservedObject var model: AppModel
  @State private var externalUserId = ""
  @State private var jwt = ""
  @State private var name = "plan"
  @State private var value = ""

  var body: some View {
    Section("This phone") {
      action("Request permission") { await model.requestPermission() }
      Button("Register") { model.registerForRemoteNotifications() }
    }
    Section(model.registered ? "User" : "User: register first") {
      TextField("External user ID", text: $externalUserId)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
      TextField("JWT (Identity verification only)", text: $jwt)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
      action("Login") { await model.login(externalUserId: externalUserId, jwt: jwt) }
        .disabled(!model.registered || externalUserId.isEmpty)
      action("Logout") { await model.logout() }.disabled(!model.registered)
    }
    Section(model.userId == nil ? "User attributes: log in first" : "User attributes") {
      TextField("Name", text: $name).textInputAutocapitalization(.never)
      TextField("Value (empty removes it)", text: $value)
      action("Save attribute") { await model.setAttribute(name: name, value: value) }
        .disabled(model.userId == nil || name.isEmpty)
    }
    Section("Push") {
      action("Opt in") { await model.optIn() }.disabled(!model.registered)
      action("Opt out") { await model.optOut() }.disabled(!model.registered)
    }
    Section("In-app messages") {
      action("Opt in to In-app") { await model.optInInApp() }.disabled(!model.registered)
      action("Opt out of In-app") { await model.optOutInApp() }.disabled(!model.registered)
    }
  }
}

private func action(_ title: String, _ work: @escaping @MainActor () async -> Void) -> some View {
  Button(title) { Task { await work() } }
}
