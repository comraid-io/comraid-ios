# Changelog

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
