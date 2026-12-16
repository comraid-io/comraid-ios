# Changelog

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
