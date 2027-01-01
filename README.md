# ComRaid Apple SDK

Swift Package for the ComRaid mobile identity loop (**Subscription** register, **Login**, **Logout**, Contact-level push opt-in/out), remote display helpers, durable delivery ACKs, and local notification schedules/timers.

Vocabulary: **Endpoint** / **Subscription**, `external_user_id`, Identity verification **JWT** (`login(externalUserId:jwt:)`). Server-side sends use **Message** / **Notification**, **Campaign**, **Single send**, **Broadcast**, and **Multi-send**.

Canonical docs: [docs.comraid.io/sdks/ios](https://docs.comraid.io/sdks/ios) (Install · Getting started · Method reference). This README stays at method-reference parity with the public Swift surface.

Package product/module: **`ComRaid`**.

## Install

**Swift Package Manager.** In Xcode, choose **File → Add Package Dependencies** and enter `https://github.com/comraid-io/comraid-ios`. Or in `Package.swift`:

```swift
.package(url: "https://github.com/comraid-io/comraid-ios", from: "0.3.0")
```

Then `import ComRaid`. Tags have no `v` prefix. New versions are not published to CocoaPods trunk.

## Getting started

Configure early with a publishable App ID, then run the identity loop. The SDK detects the APNs environment itself: `aps-environment` in `embedded.mobileprovision` (`development` → sandbox, `production` → production), the Simulator → sandbox, and no profile (App Store / TestFlight) → production. Set `apnsEnvironment` only to override detection.

```swift
try await ComRaid.shared.configure(
  .init(
    appId: "cr_app_your_id"
    // , apiBaseURL: URL(string: "http://localhost:8080")! // optional; default https://api.comraid.io
    // , apnsEnvironment: .sandbox // optional override; detected from the provisioning profile by default
  )
)

let granted = try await ComRaid.shared.requestPermission()

// In AppDelegate:
func application(
  _ application: UIApplication,
  didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
) {
  Task {
    await ComRaid.shared.setAPNsDeviceToken(deviceToken)
    try? await ComRaid.shared.register()
  }
}

try await ComRaid.shared.login(externalUserId: "user_123")
try await ComRaid.shared.login(externalUserId: "user_123", jwt: jwtFromYourBackend)
try await ComRaid.shared.logout()
try await ComRaid.shared.optOut() // Contact Opted out of the push Channel (all Subscriptions)
try await ComRaid.shared.optIn()
```

Logout makes the Subscription Inactive and clears Keychain identity; the SDK then registers a fresh Subscription. Opted out is Contact × Channel and independent of Inactive. Forward APNs tokens with `setAPNsDeviceToken` — when a Subscription credential already exists, the SDK calls `/token` automatically. Wire field is `external_user_id` (never `external_id`).

## Method reference

Depth B: signature, purpose, parameters, and return type. Examples are clustered per lifecycle group above/below — not one snippet per method.

### Configure

#### `configure(_:)`

```swift
func configure(_ configuration: ComRaidConfiguration) throws
```

Persists App ID / API base / APNs environment, sets up Keychain Subscription storage (id, credential, External user ID), restores a logged-in External user ID when present, and starts ACK flush.
Throws `ComRaidError.invalidConfiguration` when `appId` is blank (does not crash).

| Parameter | Type | Description |
|-----------|------|-------------|
| `configuration` | `ComRaidConfiguration` | `appId` (`cr_app_…`), optional `apiBaseURL` (default `https://api.comraid.io`), optional `apnsEnvironment` (overrides detection from the provisioning profile; omitted → detected), optional `storageSuiteName`, optional `displayForegroundNotifications` (`Bool?`, default not set; see [`addForegroundMessageListener`](#addforegroundmessagelistener)) |

**Returns:** `Void`

#### `setAPNsDeviceToken(_:)`

```swift
func setAPNsDeviceToken(_ tokenData: Data) async
```

Stores the APNs device token from `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`. Notifies `addTokenRefreshListener` subscribers. When a Subscription credential already exists, also calls `/token` (same path as `onPushTokenRefresh`).

| Parameter | Type | Description |
|-----------|------|-------------|
| `tokenData` | `Data` | Raw APNs device token |

**Returns:** `Void`

#### `getToken()`

```swift
func getToken() async throws -> String
```

Provider push token (APNs hex). Not a ComRaid Endpoint / Subscription id.

| Parameter | Type | Description |
|-----------|------|-------------|
| — | — | — |

**Returns:** `String` — APNs device token hex

#### `getInitialNotification()`

```swift
func getInitialNotification() -> RemoteMessageEvent?
```

Cold-start tap payload, if any. Cleared after the first successful read.

| Parameter | Type | Description |
|-----------|------|-------------|
| — | — | — |

**Returns:** `RemoteMessageEvent?`

#### `capabilities()`

```swift
func capabilities() async -> ComRaidCapabilities
```

Reads current notification authorization settings from `UNUserNotificationCenter`.

| Parameter | Type | Description |
|-----------|------|-------------|
| — | — | — |

**Returns:** `ComRaidCapabilities` (`authorizationStatus`, `notificationsEnabled`)

### Identity

#### `requestPermission(options:)` / `requestAuthorization(options:)`

```swift
func requestPermission(options: UNAuthorizationOptions = [.alert, .badge, .sound]) async throws -> Bool
func requestAuthorization(options: UNAuthorizationOptions = [.alert, .badge, .sound]) async throws -> Bool
```

Requests notification permission. When granted, registers for remote notifications. `requestAuthorization` is an alias of `requestPermission`.

| Parameter | Type | Description |
|-----------|------|-------------|
| `options` | `UNAuthorizationOptions` | Authorization options (default alert, badge, sound) |

**Returns:** `Bool` — whether permission was granted

#### `register()`

```swift
func register(tokenWaitTimeout: TimeInterval = 10) async throws
```

Fetches the current APNs token and creates or refreshes a Subscription (`mobileRegisterSubscription`). Sends a persisted Keychain credential when present so a repeat register keeps the same Subscription and Contact. When no APNs token is stored yet, waits up to `tokenWaitTimeout` (default 10 s) for `setAPNsDeviceToken`. On timeout throws `tokenTimeout` and still registers automatically when the token later arrives.

| Parameter | Type | Description |
|-----------|------|-------------|
| `tokenWaitTimeout` | `TimeInterval` | How long to wait for the APNs token (default 10) |

**Returns:** `Void`

#### `onPushTokenRefresh()`

```swift
func onPushTokenRefresh() async throws
```

Token rotation: replaces the Subscription token when a credential exists; otherwise full register (`mobileReplaceSubscriptionToken` / register).

| Parameter | Type | Description |
|-----------|------|-------------|
| — | — | — |

**Returns:** `Void`

#### `login(externalUserId:jwt:)`

```swift
func login(externalUserId: String, jwt: String? = nil) async throws
```

Binds the Subscription to a known Contact. Pass Identity verification **JWT** when the Project requires it. Persists the External user ID in the Keychain with the Subscription id and credential so `setAttributes` works after an app restart.

If your server detached this device (`DELETE /contacts/{external_user_id}/endpoints` or `DELETE /endpoints/{endpoint_id}`), the SDK registers a fresh Subscription and tries the login once more.

| Parameter | Type | Description |
|-----------|------|-------------|
| `externalUserId` | `String` | Contact External user ID (required, non-empty) |
| `jwt` | `String?` | Optional Identity verification JWT from your backend |

**Returns:** `Void`

#### `logout()`

```swift
func logout() async throws
```

Makes the Subscription **Inactive** and clears its server credential. Clears the Keychain Subscription id, credential, and External user ID, then immediately registers a fresh Subscription on a new Anonymous contact. Mobile routes refuse the old row with `401 unauthorized` or `409 subscription_inactive`. Also works when your server already detached this device.

| Parameter | Type | Description |
|-----------|------|-------------|
| — | — | — |

**Returns:** `Void`

#### `optOut()` / `optIn()`

```swift
func optOut() async throws
func optIn() async throws
```

Contact-level push Channel opt-out / opt-in (all Subscriptions for that Contact).

| Parameter | Type | Description |
|-----------|------|-------------|
| — | — | — |

**Returns:** `Void`

### Properties and Attributes

```swift
await ComRaid.shared.setDeviceProperties(
  DeviceProperties(appVersion: "1.2.3", model: "iPhone16,1", osVersion: "18.0")
)
try await ComRaid.shared.login(externalUserId: "user_123")
try await ComRaid.shared.setAttributes(["plan": "premium", "tier": 2])
```

#### Automatic Properties and sessions

On `register` and on each eligible foreground the SDK sends:

| Field | Source |
|-------|--------|
| `app_version` | Host `CFBundleShortVersionString` |
| `sdk_version` | ComRaid iOS library version |
| `device.os` / `device.os_version` / `device.model` | `UIDevice` + hardware model id |
| `locale` / `language` / `country` | Device locale / region |
| `timezone` | IANA id from the device timezone |

Foreground session POSTs are debounced (~30 minutes since last background). There is
**no** public `session` method.

#### `setDeviceProperties(_:)`

```swift
func setDeviceProperties(_ properties: DeviceProperties)
```

Optional overrides for automatically collected Properties on the next register / token /
session call. Nil fields keep the auto-collected value.

| Parameter | Type | Description |
|-----------|------|-------------|
| `properties` | `DeviceProperties` | Optional overrides (`appVersion`, `sdkVersion`, `model`, `os`, `osVersion`, `locale`, `timezone`, `language`, `country`, `extras`) |

**Returns:** `Void`

#### `setAttributes(_:)`

```swift
func setAttributes(_ attributes: sending [String: Any]) async throws
```

Upserts Contact Attributes for the logged-in Contact (`PUT /mobile/subscriptions/{id}/attributes`). Requires prior Login.

| Parameter | Type | Description |
|-----------|------|-------------|
| `attributes` | `[String: Any]` | Attribute map (empty map is a successful empty update). Pass `NSNull()` for a key to remove that Attribute. |

**Returns:** `Void`

### Remote notifications and ACKs

```swift
await ComRaid.shared.handleRemoteNotification(userInfo: userInfo, appInForeground: true)
let options = await ComRaid.shared.presentationOptions(for: userInfo)
await ComRaid.shared.handleNotificationResponse(response)
try await ComRaid.shared.presentNotification(event)
await ComRaid.shared.acknowledgeDelivered(deliveryId: id, attributionToken: token)
await ComRaid.shared.acknowledgeOpened(deliveryId: id, attributionToken: token, actionId: "accept")
await ComRaid.shared.flushAcks()
```

Delivered/opened ACKs use a durable UserDefaults queue that survives background delivery. `flushAcks` is safe on launch when `configure` has persisted. Receive never auto-marks opened (ADR 0006). Data-only Notifications (`cr_data_only`) never auto-present; use `presentNotification` for optional tray promotion.

API `content.push.deep_link` arrives as `cr_deep_link` in `userInfo`. Read it in your open handler and navigate yourself — the SDK does **not** auto-open URLs. For standard APNs alerts, `sound`, `subtitle`, `badge`, and `thread-id` are applied by the system from the aps payload; `presentNotification` / `RemoteNotificationDisplay.present(data:)` apply `cr_sound`, `cr_badge`, `cr_thread_id`, `cr_subtitle` (or the matching `aps` / `aps.alert` fields) and attach `cr_image_url`. Received events also carry `androidChannelId` and `priority` (`high` / `normal`) when present in the payload. iOS data-only delivery is best-effort when the OS runs the app.

#### `handleRemoteNotification(userInfo:appInForeground:)`

```swift
func handleRemoteNotification(userInfo: [AnyHashable: Any], appInForeground: Bool = true) async
```

Registers action categories from `cr_*` payload keys, enqueues a delivered ACK, and notifies foreground/background receive listeners. `presentNotification` copies and Local notifications also come back through your notification delegate; the SDK recognises them and does nothing here, so pass everything on.

| Parameter | Type | Description |
|-----------|------|-------------|
| `userInfo` | `[AnyHashable: Any]` | Remote notification `userInfo` |
| `appInForeground` | `Bool` | Routes the event to foreground vs background listeners |

**Returns:** `Void`

#### `presentationOptions(for:)`

```swift
func presentationOptions(for userInfo: [AnyHashable: Any]) -> UNNotificationPresentationOptions
```

Options for `userNotificationCenter(_:willPresent:…)`. Call it after `handleRemoteNotification`. Data-only never presents; otherwise the table under [`addForegroundMessageListener`](#addforegroundmessagelistener) applies. `presentNotification` copies and Local notifications always present.

| Parameter | Type | Description |
|-----------|------|-------------|
| `userInfo` | `[AnyHashable: Any]` | Remote notification `userInfo` |

**Returns:** `UNNotificationPresentationOptions`

#### `handleNotificationResponse(_:)`

```swift
func handleNotificationResponse(_ response: UNNotificationResponse) async
```

Enqueues an opened ACK when the payload has delivery attribution (optional action button id from the response) and notifies opened listeners, including taps on SDK-presented remote promotions and on immediate or scheduled Local notifications. Local notification taps carry `title`, `body`, `data`, and `actionId` and do not ACK.

| Parameter | Type | Description |
|-----------|------|-------------|
| `response` | `UNNotificationResponse` | Tap / action response from the system |

**Returns:** `Void`

#### `handleNotificationOpen(userInfo:actionId:)`

```swift
func handleNotificationOpen(userInfo: [AnyHashable: Any], actionId: String? = nil) async
```

ObjC / RN-friendly open path equivalent to `handleNotificationResponse`.

| Parameter | Type | Description |
|-----------|------|-------------|
| `userInfo` | `[AnyHashable: Any]` | Notification `userInfo` |
| `actionId` | `String?` | Optional action button id |

**Returns:** `Void`

#### Countdown and Pinned Notifications

A notification on iOS cannot tick, so a countdown runs as a **Live Activity** (lock screen and Dynamic Island). Pinning is ignored on iOS.

- **Timers:** `startTimer(..., showCountdown: true)` starts a Live Activity that counts down while the timer runs; the "time's up" notification still fires at the end. Pause and cancel remove it; resume starts it again.
- **Pushes:** a push with `countdown` starts the same Live Activity on iOS 17.2 and later, when the app registered a push-to-start token (the SDK does this for you). Otherwise it arrives as an ordinary alert, so a device never loses the notification.
- **Setup:** add the `ComRaidWidgets` product to a Widget Extension and include `ComRaidCountdownLiveActivity()` in its bundle, and set `NSSupportsLiveActivities` to YES in your app's Info.plist. Without them, or with Live Activities turned off, or before iOS 16.2, the countdown is skipped and the notification is ordinary.
- An activity cannot end itself while the app is not running, so it shows "Time's up" at zero and is removed the next time the app comes to the foreground (or after at most 8 hours).

```swift
// MyWidgets/MyWidgets.swift (Widget Extension target, depends on ComRaidWidgets)
import ComRaidWidgets
import SwiftUI
import WidgetKit

@main
struct MyWidgets: WidgetBundle {
  var body: some Widget {
    ComRaidCountdownLiveActivity()
  }
}
```

The SDK also exposes the options on receive events (`countdownEndsAt: Date?`, `pinnedUntil: Date?`, nil when not set) so your app can use them, for example to call `removeNotification(id:)` itself. With a Data-only Notification the values travel through `presentNotification`.

#### `removeNotification(id:)`

```swift
func removeNotification(id: String) async
```

Removes a shown push from Notification Center. Works for pushes the system showed and ones posted with `presentNotification`. A blank or unknown id does nothing. The app has to be running to call it.

| Parameter | Type | Description |
|-----------|------|-------------|
| `id` | `String` | The receive event's `deliveryId` (Test sends have none) |

**Returns:** `Void`

#### `presentNotification(_:)` / `presentNotification(data:)`

```swift
func presentNotification(_ event: RemoteMessageEvent) async throws
func presentNotification(data: [String: String]) async throws
```

Posts a local tray item from title/body/actions (optional promotion). Requires a non-blank title. Body/action taps flow through `handleNotificationResponse` / `handleNotificationOpen` and auto-ACK opened. Presentation fields travel on the event (`imageUrl`, `subtitle`, `sound`, `badge`, `threadId`, `androidChannelId`, `priority`), so either form applies them (iOS draws image, subtitle, sound, badge and thread; `androidChannelId` is carried for parity and not drawn).

| Parameter | Type | Description |
|-----------|------|-------------|
| `event` / `data` | `RemoteMessageEvent` / `[String: String]` | Message to present |

**Returns:** `Void`

#### `addForegroundMessageListener`

Runs only while the app is open. Once you add it, you decide what to show: call `presentNotification`, show your own UI, or do nothing. `displayForegroundNotifications` in the configuration overrides that:

| `displayForegroundNotifications` | No foreground listener | With a foreground listener |
|---|---|---|
| Not set (`nil`, default) | Shows | Your listener decides |
| `true` | Shows | Shows, and your listener runs |
| `false` | Hidden | Hidden, and your listener runs |

- `presentNotification` and Local notifications show whatever the setting is. Showing the same Delivery twice leaves one Notification.
- A Data-only Notification never shows by itself. It reaches your listener, which can show it.
- A Notification your listener ignores still counts as Delivered. If you show your own UI, report a tap with `acknowledgeOpened`.
- Removing your last foreground listener brings automatic display back.
- Pushes that arrive while the app is closed or in the background are not affected.
- If another library owns your `UNUserNotificationCenterDelegate` and does not call `presentationOptions(for:)`, that library decides instead.

#### `addForegroundMessageListener` / `addBackgroundMessageListener` / `addNotificationOpenedListener` / `addTokenRefreshListener`

Register receive/open/token listeners (tokens from `ComRaidListenerToken` for removal). Same event shape as React Native `onMessage` / background / opened / token refresh.

#### `setBackgroundHandlerRegistered(_:)`

```swift
func setBackgroundHandlerRegistered(_ registered: Bool)
```

Marks that a JS background message handler is registered (RN). Receive still never auto-opens.

#### `acknowledgeDelivered(deliveryId:attributionToken:)`

```swift
func acknowledgeDelivered(deliveryId: String, attributionToken: String) async -> Bool
```

Enqueues and flushes a delivered ACK. Returns `false` when ids are blank or the ACK queue is unavailable.

| Parameter | Type | Description |
|-----------|------|-------------|
| `deliveryId` | `String` | Delivery id (`cr_delivery_id`) |
| `attributionToken` | `String` | Attribution token (`cr_attribution_token`) |

**Returns:** `Bool`

#### `acknowledgeOpened(deliveryId:attributionToken:actionId:)`

```swift
func acknowledgeOpened(deliveryId: String, attributionToken: String, actionId: String? = nil) async -> Bool
```

Enqueues and flushes an opened ACK.

| Parameter | Type | Description |
|-----------|------|-------------|
| `deliveryId` | `String` | Delivery id |
| `attributionToken` | `String` | Attribution token |
| `actionId` | `String?` | Optional action button identifier |

**Returns:** `Bool`

#### `flushAcks()`

```swift
func flushAcks() async
```

Flushes any durable ACK backlog.

| Parameter | Type | Description |
|-----------|------|-------------|
| — | — | — |

**Returns:** `Void`

### Live activities

Live activities put one thing on the lock screen and in the Dynamic Island that changes for hours: a delivery, a ride, a score. Your app defines the Live Activity (its `ActivityAttributes` and Widget Extension) and starts it with Apple's API. ComRaid keeps your backend able to update it: the SDK sends Apple's per-activity update token to ComRaid, and your server then updates or ends the activity through the ComRaid API (`POST /activities/{activity_id}/updates`).

Requirements: iOS 16.2 or later (the SDK still supports iOS 15; these methods are gated with `@available(iOS 16.2, *)`), `NSSupportsLiveActivities` set to `YES` in your app's `Info.plist`, a Widget Extension that draws the activity, and the activity started with `pushType: .token`. The Contact must be logged in: ComRaid refuses activity tokens from anonymous Subscriptions, so the SDK waits and sends the token once they are.

```swift
let activity = try Activity.request(
  attributes: DeliveryAttributes(orderId: "order_8392"),
  content: .init(state: .init(status: "preparing"), staleDate: nil),
  pushType: .token
)
await ComRaid.shared.trackActivity(activity, id: "order_8392", type: "delivery")
```

#### Generic activity: `startActivity` / `updateActivity`

When you do not want to define your own `ActivityAttributes` (React Native and Expo apps, or one layout for several kinds of activity), start the SDK's generic activity, `ComRaidActivityAttributes`. Its fixed part and its changing part are free-form JSON, and you write only the layout.

```swift
try await ComRaid.shared.startActivity(
  id: "order_8392", type: "delivery",
  attributes: ["orderNumber": .string("8392")],
  content: ["status": .string("preparing"), "progress": .number(10)]
)
```

- **Layout:** add `ComRaidGenericLiveActivity()` from the `ComRaidWidgets` product to your Widget Extension for a ready layout, or draw `ActivityConfiguration(for: ComRaidActivityAttributes.self)` yourself. Read values with typed accessors: `context.state.data.string("status")`, `.int("eta_minutes")`, `.double`, `.bool`, `.object`, `.array`. A missing key, or one of another type, is `nil`.
- **The ready layout reads these keys** from the content state first and then the attributes: `title`, `body`, `status`, `progress` (0 to 100), `icon` (an SF Symbol), `color` (`#RRGGBB`) and `background` (`#RRGGBB` or `#RRGGBBAA`). Your server can send `background` and `color` in `content_state` to restyle an activity without an app release.
- **Server updates:** the `content_state` you send in `POST /activities/{activity_id}/updates` is the content state as it is, so its JSON keys are the keys your layout reads. The SDK tracks the activity and sends its update token like any other.
- **No launch call:** generic activities that outlived the app are tracked again when the SDK is configured. `trackRunningActivities` is only for activities with your own attributes.
- **`updateActivity(id:content:staleDate:)`** changes a running generic activity from the app, with no server call.
- Starting an id that is already running returns it unchanged. Errors are `ComRaidActivityError`: `unsupported` (before iOS 16.2), `disabled` (Live Activities off for the app), `invalidActivityId`, `invalidActivityType`, `tooLarge` (Apple allows about 4 KB for attributes and content together), `notRunning` and `startFailed`.
- `capabilities()` has `liveActivitiesEnabled`, and `await ComRaid.shared.areLiveActivitiesEnabled` reads it alone.

#### `trackActivity(_:id:type:)`

```swift
@available(iOS 16.2, *)
func trackActivity<Attributes: ActivityAttributes>(_ activity: Activity<Attributes>, id: String, type: String) async
```

Tell ComRaid about a Live activity you just started. `id` is your own activity id, the same one you use in the ComRaid API; use letters, digits and `. _ : -` (up to 128 characters). `type` names the kind of activity, for example `"delivery"`. The SDK sends the update token and every rotation (the newest token wins), retries network errors a few times, and reports when the activity ends or the user dismisses it. Tracking the same id again replaces the earlier tracking.

#### `trackRunningActivities(of:type:id:)`

```swift
@available(iOS 16.2, *)
func trackRunningActivities<Attributes: ActivityAttributes>(
  of attributes: Attributes.Type, type: String, id: @Sendable (Activity<Attributes>) -> String
) async
```

Re-attach to the activities still running when your app launches. Activities outlive your process, and the SDK cannot list `Activity<Attributes>` for types it does not know, so call this once at launch for each of your attribute types:

```swift
await ComRaid.shared.trackRunningActivities(of: DeliveryAttributes.self, type: "delivery") {
  $0.attributes.orderId
}
```

#### `endActivity(id:)`

```swift
func endActivity(id: String) async -> Bool
```

End a tracked Live activity now and remove it from the lock screen. Returns `false` for an id that is not tracked. ComRaid is told it ended.

#### `trackedActivities()`

```swift
func trackedActivities() async -> [ComRaidTrackedActivity]
```

The activities the SDK is tracking in this process, as `ComRaidTrackedActivity(id:type:)`, sorted by id.

### Local schedules

```swift
try await ComRaid.shared.presentLocalNotification(
  ComRaidNotification(
    id: "quiz-1",
    title: "Play now",
    body: "Your quiz is ready.",
    actions: [.init(id: "START_QUIZ", text: "Start Quiz")]
  )
)
try await ComRaid.shared.schedule(
  ComRaidScheduleRequest(
    notification: ComRaidNotification(
      id: "promo-1",
      title: "Reminder",
      body: "Your offer expires soon."
    ),
    triggerDate: Date().addingTimeInterval(3600)
  )
)
let pending = try ComRaid.shared.pendingSchedules()
try ComRaid.shared.cancel(id: "promo-1")
```

#### `presentLocalNotification(_:)`

```swift
func presentLocalNotification(_ notification: ComRaidNotification) async throws
```

Shows a Local notification immediately. Reusing an `id` replaces the existing notification for that `id`. Body and action taps flow through `handleNotificationResponse` / `handleNotificationOpen` with `title`, `body`, `data`, and `actionId`. Local notifications never send a remote opened ACK.

| Parameter | Type | Description |
|-----------|------|-------------|
| `notification` | `ComRaidNotification` | Local notification content |

**Returns:** `Void`

#### `schedule(_:)`

```swift
func schedule(_ request: ComRaidScheduleRequest) async throws
```

Schedules a Local notification at `triggerDate` and persists it. Trigger must be in the future. `id`, `title`, and `body` must be non-blank.

`ComRaidNotification` takes up to 3 `actions` (`id`, `text`, optional `icon`), optional `sound` (defaults to the SDK default sound), `pinned` (default `false`), and `pinnedDuration` in seconds (default 8 hours). When `pinned` is true the duration must be above 0 and at most 24 hours, else `invalidDuration` is thrown. iOS ignores pinning and shows an ordinary notification. Invalid `actions` (more than 3, blank `id`/`text`, or duplicate `id`s) fail fast.

| Parameter | Type | Description |
|-----------|------|-------------|
| `request` | `ComRaidScheduleRequest` | `notification` + `triggerDate` |

**Returns:** `Void`

#### `pendingSchedules()`

```swift
func pendingSchedules() throws -> [ComRaidScheduleRequest]
```

Returns persisted schedules whose `triggerDate` is still in the future, sorted ascending.

| Parameter | Type | Description |
|-----------|------|-------------|
| — | — | — |

**Returns:** `[ComRaidScheduleRequest]`

#### `cancel(id:)`

```swift
func cancel(id: String) throws
```

Cancels a pending local schedule, removes the Local notification if it is already shown, and marks a matching timer cancelled if present.

| Parameter | Type | Description |
|-----------|------|-------------|
| `id` | `String` | Notification / schedule id |

**Returns:** `Void`

### Timers (iOS-only lifecycle)

```swift
let timer = try await ComRaid.shared.startTimer(
  id: "focus-1",
  duration: 25 * 60,
  notification: ComRaidNotification(
    id: "focus-1",
    title: "Focus complete",
    body: "Your timer has finished."
  )
)
_ = try ComRaid.shared.pauseTimer(id: "focus-1")
_ = try await ComRaid.shared.resumeTimer(id: "focus-1")
let all = try ComRaid.shared.timers()
try ComRaid.shared.cancelTimer(id: "focus-1")
```

`pauseTimer` / `resumeTimer` / `cancelTimer` / `timers` are Local notification timer lifecycle APIs (parity with Android and React Native).

#### `startTimer(id:duration:notification:)`

```swift
func startTimer(id: String, duration: TimeInterval, notification: ComRaidNotification, showCountdown: Bool = false) async throws -> ComRaidTimer
```

Starts a countdown timer that fires a local notification when complete. `duration` must be finite and greater than 0.

| Parameter | Type | Description |
|-----------|------|-------------|
| `id` | `String` | Timer id (also forces `notification.id`) |
| `duration` | `TimeInterval` | Seconds until fire |
| `notification` | `ComRaidNotification` | Local notification content |
| `showCountdown` | `Bool` | Shows a live countdown while the timer runs: a notification chronometer on Android, a Live Activity on iOS 16.2 and later (see [Countdown and Pinned Notifications](#countdown-and-pinned-notifications)). When true, `duration` must be at most 24 hours, else `invalidDuration` |

**Returns:** `ComRaidTimer`

#### `pauseTimer(id:)`

```swift
func pauseTimer(id: String) throws -> ComRaidTimer
```

Pauses a running timer, clears its pending system request, and stores remaining duration.

| Parameter | Type | Description |
|-----------|------|-------------|
| `id` | `String` | Timer id |

**Returns:** `ComRaidTimer` (state `.paused`)

#### `resumeTimer(id:)`

```swift
func resumeTimer(id: String) async throws -> ComRaidTimer
```

Resumes a paused timer from remaining duration.

| Parameter | Type | Description |
|-----------|------|-------------|
| `id` | `String` | Timer id |

**Returns:** `ComRaidTimer` (state `.running`)

#### `cancelTimer(id:)`

```swift
func cancelTimer(id: String) throws
```

Cancels a timer and removes its pending schedule.

| Parameter | Type | Description |
|-----------|------|-------------|
| `id` | `String` | Timer id |

**Returns:** `Void`

#### `timers()`

```swift
func timers() throws -> [ComRaidTimer]
```

Lists persisted timers (`running`, `paused`, `cancelled`, `completed`).

| Parameter | Type | Description |
|-----------|------|-------------|
| — | — | — |

**Returns:** `[ComRaidTimer]`

### Display helpers (`RemoteNotificationDisplay`)

Use these to build `UNNotificationContent` and action categories from `cr_*` payload keys (app-rendered / data-heavy paths). Not required for typical OS-presented Notifications.

| Method | Returns | Purpose |
|--------|---------|---------|
| `content(from:)` | `UNMutableNotificationContent` | Title/body/subtitle/userInfo, `cr_sound` / `cr_badge` / `cr_thread_id` (+ category when actions present) |
| `categories(from:)` | `[UNNotificationCategory]` | Action buttons from payload |
| `categoryIdentifier(for:)` | `String` | Fixed `comraid.actions` (matches server APNs category) |
| `registerCategories(from:)` | `Void` (async) | Merges categories into `UNUserNotificationCenter` |
| `present(data:)` | `Void` (async throws) | Post a local tray item immediately |
| `enrich(_:storageSuiteName:)` | `UNNotificationContent` (async) | Notification Service Extension: attach `cr_image_url`, register action buttons, send delivered ACK (pass App Group `storageSuiteName`) |

#### Images and action buttons (Notification Service Extension)

The server sets `mutable-content` when a push has an image or action buttons. iOS only shows the image (and, on a cold device, the buttons) when a Notification Service Extension adds them. The same `enrich` path sends the delivered ACK. Share an App Group as `storageSuiteName` between the app and the extension so config and the ACK queue are readable. Add an extension target that links `ComRaid`:

```swift
import ComRaid
import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
  override func didReceive(
    _ request: UNNotificationRequest,
    withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    Task {
      contentHandler(
        await RemoteNotificationDisplay.enrich(
          request,
          storageSuiteName: "group.com.example.app.comraid"
        )
      )
    }
  }
}
```

`ComRaid` is extension-safe: `requestPermission`, `requestAuthorization` and the bridge's `requestNotificationPermission` are unavailable in app extensions, and nothing else in the module needs `UIApplication`. Images are downloaded over http(s) with a 10 s timeout and a 5 MB cap (JPEG, PNG, GIF, HEIC); on failure the original content is shown. ObjC hosts can call `ComraidBridge.shared.enrichNotificationRequest(_:storageSuiteName:completion:)`.

### In-app messages

In-app messages are shown inside your app: a modal, a banner at the top or bottom, or a full-screen layout, with up to two buttons. They need no notification permission. The SDK fetches eligible messages each time the app comes to the foreground from the background (and at launch), shows at most one per foreground once a window is available, and reports impressions, clicks and dismissals for you. Each Contact sees a message once. You can opt a Contact out separately from push.

You route deep links yourself: when a button is tapped the SDK reports the click and closes the message, and your listener receives the button (including its `deepLink`). The SDK never opens a link. To draw the message yourself, set a presenter. The default layouts need a UIKit window scene; apps without scenes can use a presenter.

```swift
final class Router: InAppMessageListener {
  func didClick(_ message: InAppMessage, button: InAppButton) {
    if let link = button.deepLink { open(link) }
  }
}
let token = await ComRaid.shared.addInAppMessageListener(router)
```

#### `setInAppMessagePresenter(_:)`

```swift
func setInAppMessagePresenter(_ presenter: InAppMessagePresenter?) async
// typealias InAppMessagePresenter = @MainActor @Sendable (InAppMessage, any InAppMessageHandle, [String: String]) -> Void
```

Draw In-app messages yourself. While a presenter is set the SDK draws nothing: it calls your closure with the message, a handle and the current triggers, and you report what happened through the handle. Pass `nil` to return to the SDK layouts. May be called before `configure`.

| Handle method | Meaning |
|---------------|---------|
| `impression()` | The message is on screen. Recorded once. |
| `clicked(buttonId:)` | The user tapped that button. Unknown ids are ignored. |
| `dismissed()` | The user closed it. Recorded once. If a button was tapped first, the click is the outcome: listeners still see the message close, but no dismissal is recorded. |

A Dashboard Test send reaches the presenter too (`message.isTest`); the handle makes no ACKs for it.

#### `addInAppMessageListener(_:)`

```swift
func addInAppMessageListener(_ listener: any InAppMessageListener) async -> ComRaidListenerToken
```

Observe `willDisplay`, `didDisplay`, `willDismiss`, `didDismiss` and `didClick(_:button:)`. A listener only observes: it cannot change or suppress a message. Every method has a no-op default. The SDK keeps a strong reference until you remove it.

#### `removeInAppMessageListener(_:)`

```swift
func removeInAppMessageListener(_ token: ComRaidListenerToken) async
```

Stop observing.

#### `addTrigger(key:value:)`

```swift
func addTrigger(key: String, value: String) async
```

Set a local trigger. Triggers stay on the device and are passed to your presenter. They do not yet decide which message is shown: ComRaid messages carry no trigger rules.

#### `addTriggers(_:)`

```swift
func addTriggers(_ triggers: [String: String]) async
```

Set several triggers at once.

#### `removeTrigger(key:)`

```swift
func removeTrigger(key: String) async
```

Remove one trigger.

#### `clearTriggers()`

```swift
func clearTriggers() async
```

Remove all triggers.

#### `getTriggers()`

```swift
func getTriggers() -> [String: String]
```

The triggers currently set.

#### `setInAppMessagesPaused(_:)`

```swift
func setInAppMessagesPaused(_ paused: Bool) async
```

Pause or resume showing In-app messages on this device. A message waits while paused and shows after you resume.

#### `isInAppMessagesPaused()`

```swift
func isInAppMessagesPaused() -> Bool
```

Whether showing is paused.

#### `optOutInApp()`

```swift
func optOutInApp() async throws
```

Opt this Contact out of In-app messages. This is the `in_app` channel and is independent of push `optOut()`. Cached messages stop showing at once.

#### `optInInApp()`

```swift
func optInInApp() async throws
```

Opt this Contact back in.

### Models

| Type | Role |
|------|------|
| `ComRaidConfiguration` | App ID, API base URL, `APNsEnvironment`, optional storage suite, `displayForegroundNotifications` |
| `APNsEnvironment` | `.sandbox` / `.production` |
| `DeviceProperties` | Overrides for auto-collected Properties on register / token / session |
| `RemoteMessageEvent` / `RemoteMessageAction` | RNFirebase-shaped receive/open payload (`imageUrl`, `subtitle`, `sound`, `badge`, `threadId`, `androidChannelId`, `priority`, `countdownEndsAt`, `pinnedUntil`) |
| `ComRaidListenerToken` | Opaque token for removing receive listeners |
| `RemoteDisplayPolicy` | Foreground presentation options for data_only / alert |
| `ComRaidNotification` | Local notification content (`actions`, `sound`) |
| `ComRaidNotificationAction` | Local notification action button (`id`, `text`, optional `icon`) |
| `ComRaidScheduleRequest` | Local schedule (`notification` + `triggerDate`) |
| `ComRaidCapabilities` / `ComRaidAuthorizationStatus` | Permission snapshot from `capabilities()` |
| `ComRaidTimer` | Timer state (`running` / `paused` / `cancelled` / `completed`) |
| `InAppMessage` | An In-app message: `id`, `layout`, `title`, `body`, `imageURL`, `buttons`, display window (`startAt`, `endAt`) and `isTest` |
| `InAppButton` | `id`, `label` and optional `deepLink` (your app routes it) |
| `InAppLayout` | `.modal`, `.bannerTop`, `.bannerBottom`, `.fullscreen` |
| `InAppMessageHandle` / `InAppMessagePresenter` / `InAppMessageListener` | Report outcomes, draw messages yourself, observe messages |

## Errors

Public `ComRaidError` cases:

| Case | When |
|------|------|
| `notConfigured` | Called before `configure` |
| `notReady` | Missing Subscription credential or Login required (e.g. `setAttributes`) |
| `tokenTimeout` | APNs token did not arrive before `register` wait elapsed (RN reject code `tokenTimeout`) |
| `invalidIdentifier` | Empty External user ID |
| `invalidConfiguration(String)` | Blank App ID on `configure` |
| `triggerMustBeInFuture` | Invalid schedule/timer duration or past trigger |
| `timerNotFound` | Unknown timer id |
| `timerNotPaused` | Pause/resume state mismatch |
| `persistenceFailed` | Local store write failed after scheduling |
| `apiError(String)` | Mobile API failure message |
| `invalidDuration(String)` | `pinnedDuration` or a countdown timer outside the 24 hour limit |

## Objective-C bridge

`ComRaidObjCBridge` (`@objc(ComraidBridge)`) exposes the mobile host surface for React Native / ObjC: configure (including `displayForegroundNotifications`), APNs token, `onPushTokenRefresh`, permission (default or explicit option strings), register, login/logout, opt-in/out, capabilities, `presentLocalNotification`, schedule/cancel/pendingSchedules, `startTimer` / `pauseTimer` / `resumeTimer` / `cancelTimer` / `timers`, `removeNotification`, `setDeviceProperties`, Attributes, ACK helpers, `listActivities` / `endActivity` (Live activities), `getToken`, `getInitialNotification`, `presentNotification`, `enrichNotificationRequest` (Notification Service Extension), receive event emitter, and remote handle/presentation helpers.

`schedule` and `startTimer` have overloads taking `pinned` and `pinnedDurationMillis` (0 means the 8 hour default), `startTimer` also `showCountdown`. `presentLocalNotification` and a `schedule` overload take `actions` (`[{id, text, icon?}]`) and optional `sound`. Event dictionaries carry `countdownEndsAt` and `pinnedUntil` as epoch milliseconds, absent when not set.

Direct `RemoteNotificationDisplay` builders stay Swift-only. Prefer the Swift `ComRaid` actor when possible.

## Sessions

`POST /mobile/subscriptions/{id}/session` runs automatically from the SDK on eligible
foregrounds (see Automatic Properties and sessions). Hosts should not call it directly
and should not invent a public client method.

If your server detached this device, the next session call registers a fresh anonymous Subscription. The previous user is not logged back in: call `login` again when someone signs in to your app.

## Releasing

Git tags are the SPM release version. Use SemVer **without** a `v` prefix so the tag matches `ComRaid.podspec` `source.tag` (`spec.version.to_s`):

| Tag | Podspec / SPM |
|-----|---------------|
| `0.3.0` | `spec.version = "0.3.0"` → fetches `tag: "0.3.0"` |

Do **not** tag `v0.3.0`. Bump `ComRaid.podspec` `spec.version` first, keep `Package.swift` / podspec minimum iOS at **15.0**, then:

```bash
pod lib lint ComRaid.podspec
xcodebuild -scheme ComRaid-Package -destination 'platform=iOS Simulator,name=iPhone 16,OS=18.4' test
git tag 0.3.0
git push origin 0.3.0
```

SPM consumers resolve the tag directly from the GitHub repo, so pushing the tag is the release.

## Tests

`Package.swift` is iOS-only (no macOS host target). Host `swift test` is not supported; run the SwiftPM scheme on a simulator (pin `OS=` when multiple runtimes exist):

```bash
xcodebuild -scheme ComRaid-Package -destination 'platform=iOS Simulator,name=iPhone 16,OS=18.4' build test
pod lib lint ComRaid.podspec
```
