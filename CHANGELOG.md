# Changelog

## Unreleased

### Changed

- **A foreground message listener now decides what shows while the app is open.** If your app calls `addForegroundMessageListener` and does not set `displayForegroundNotifications`, pushes no longer show by themselves while the app is open: call `presentNotification` in the listener, or set `displayForegroundNotifications` to `true` to keep the old behaviour. Apps without a foreground listener, and pushes that arrive in the background, are not affected.
- `ComRaidConfiguration.displayForegroundNotifications` is now `Bool?`, where `nil` (the default) means not set. Code that passes `true` or `false` compiles as before.
### Fixed

- **`presentNotification` and Local notifications show while the app is open** even when `displayForegroundNotifications` is `false`, and no longer run the foreground listener again. If your notification delegate had its own check for them, you can remove it.
- **Presenting a push that is already showing leaves one Notification** instead of two.
- **The SDK recovers after your server detaches a device.** Before, `login()` and `logout()` failed on that phone until the app called `register()`. Now `login()` registers a fresh Subscription and tries once more, `logout()` counts as logged out, and the next session on app open registers a fresh anonymous Subscription. The previous user is never logged back in.
- **The stored user is cleared whenever registering returns a different Subscription**, because a new one starts out anonymous. `setAttributes` then reports that nobody is logged in instead of being refused by the server.

## 0.3.0

### Added

- **A generic Live activity, for apps that do not want to define their own.** `ComRaidActivityAttributes` holds free-form JSON whose values keep their types, so you write only the layout and one layout can switch on the activity type. Start one with `ComRaid.shared.startActivity(id:type:attributes:content:staleDate:)` and change it with `updateActivity(id:content:staleDate:)`. The `content_state` your server sends in an update is the content state as it is.
- **A ready layout:** `ComRaidGenericLiveActivity` in the `ComRaidWidgets` product reads `title`, `body`, `status`, `progress`, `icon`, `color` and `background`, so your server can restyle an activity without an app release.
- **Typed accessors** on the JSON data: `string`, `int`, `double`, `bool`, `object` and `array`.
- **`ComRaidActivityError`** says what to fix: `unsupported`, `disabled`, `invalidActivityId`, `invalidActivityType`, `tooLarge`, `notRunning` and `startFailed`.
- **`liveActivitiesEnabled`** in `capabilities()`, and `areLiveActivitiesEnabled`.
- Generic activities that outlived the app are tracked again when the SDK is configured, so there is no call to make at launch.

## 0.2.4

- Version aligned with `@comraid/react-native` 0.2.4 and the Android SDK 0.2.4. No SDK code changes since 0.2.3.

## 0.2.3

- Version aligned with `@comraid/react-native` 0.2.3 and the Android SDK 0.2.3. No SDK code changes since 0.2.2.

## 0.2.2

- On the Simulator, and for an iOS app running on a Mac, the `device` map sent at registration now has `is_emulator: true`. Real iPhones and iPads send the same payload as before. `DeviceProperties` has a new optional `isEmulator` field.
- New `didFailToRegisterForRemoteNotifications(_:)`. Call it from `application(_:didFailToRegisterForRemoteNotificationsWithError:)` and `register()` fails at once with a `ComRaidError.apiError` whose message names the likely causes (missing `aps-environment` entitlement or Push Notifications capability, Simulator, no network), instead of waiting out `tokenTimeout`. A token that arrives later still registers.
- The `tokenTimeout` message now names the same causes and the AppDelegate forwarding step.
- Keychain writes check their result. A duplicate item is updated in place. If the Keychain refuses a write, the value is kept in memory for the process and the status code is logged (never the value).

## 0.2.1

- The Objective-C bridge's `startTimer` takes a countdown style (`top` or `rightSide`), so React Native can use it.

## 0.2.0

- A timer started with `showCountdown` now shows a ticking countdown as a Live Activity on iOS 16.2 and later. Add the new `ComRaidWidgets` product to a Widget Extension to draw it.
- The SDK registers Apple's push-to-start token (iOS 17.2 and later), so a push with a countdown can start the same Live Activity.
- `ComRaidTimer` has a new `showCountdown` property.
- `startTimer` takes `countdownStyle`, as on Android. With `.rightSide` the countdown rests at 00:00 and no second notification is posted.

## 0.1.1

- Added an Apple privacy manifest (`PrivacyInfo.xcprivacy`).
- Added a security policy.

## 0.1.0

- First public release through Swift Package Manager.
