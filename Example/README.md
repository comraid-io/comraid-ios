# ComRaid iOS example

A small SwiftUI app that uses the local `ComRaid` Swift package (`..`): configure, request permission, register (forwarding the APNs token), Login / Logout, push opt-out / opt-in, an event log, and opened / deep link handling. It includes a Notification Service Extension that shares the App Group `group.io.comraid.example.ios` with the app. It does not use Firebase; the SDK talks to APNs.

| | |
|---|---|
| Bundle ID | `io.comraid.example.ios` |
| Extension bundle ID | `io.comraid.example.ios.NotificationService` |
| Deep link scheme | `comraidexample://` |
| Requirements | Xcode 16 or later, iOS 15 or later |

## Configure

```sh
cd Example
cp Config/Local.example.xcconfig Config/Local.xcconfig
```

Set `COMRAID_APP_ID` (your Project's publishable App ID) and, if needed, `COMRAID_API_BASE_URL` (default `http://localhost:8080`). `Local.xcconfig` is gitignored. In xcconfig files write URLs as `http:/$()/localhost:8080`, because `//` starts a comment.

Plain `http` is allowed for local addresses only (`NSAllowsLocalNetworking`).

## Run on a simulator

Open `ComRaidExample.xcodeproj`, choose the `ComRaidExample` scheme and Run. Or:

```sh
xcodebuild -project ComRaidExample.xcodeproj -scheme ComRaidExample \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -derivedDataPath /tmp/comraid-example build
xcrun simctl boot 'iPhone 18 Pro'
xcrun simctl install 'iPhone 18 Pro' /tmp/comraid-example/Build/Products/Debug-iphonesimulator/ComRaidExample.app
xcrun simctl launch 'iPhone 18 Pro' io.comraid.example.ios
```

Then:

1. **Request permission** and allow. The app receives an APNs token, forwards it with `setAPNsDeviceToken` and calls `register()`. The log shows `register: ok` when your API is reachable. **Register** repeats this.
2. **Login** with an External user ID (add a JWT if the Project requires Identity verification), then **Logout**.

The SDK reports the notification permission to ComRaid on register, after **Request permission**, and when the app comes
back to the front after a change in Settings. The Dashboard shows it on the Contact's Endpoint.

The Subscription is kept in the Keychain, so it can outlive deleting the app from a simulator.

## Test pushes with `simctl`

The files in `Payloads/` follow the APNs shapes in [`../contracts/push-payload`](../contracts/push-payload).

```sh
xcrun simctl push 'iPhone 18 Pro' io.comraid.example.ios Payloads/alert.apns
xcrun simctl push 'iPhone 18 Pro' io.comraid.example.ios Payloads/alert-actions.apns
xcrun simctl push 'iPhone 18 Pro' io.comraid.example.ios Payloads/alert-countdown-pinned.apns
```

- With the app in the foreground, `alert.apns` logs `received (foreground)` and the example's handler shows it. On the
  **Local** tab you can choose what the handler does (none, show it, its own popup, a Local notification, or ignore it)
  and the value of `displayForegroundNotifications`.
- With the app in the background or closed, tapping the banner logs `opened` and shows the deep link `comraidexample://orders/42`.
- The delivery id and attribution token are made up, so a real API will not accept their ACKs.

What `simctl push` cannot do:

- **It does not run the Notification Service Extension.** `alert-actions.apns` therefore arrives without its image, and without action buttons unless the app has already registered that button set. Test the extension with real APNs delivery. (`cdn.example.com` image URLs are placeholders; use a real image URL.)
- **It rejects `data-only.apns`** ("Notification has no user visible content"), because a Data-only Notification has only `content-available`. The file is here as the contract shape. When such a push reaches the app in the background, the example shows it with `presentNotification`; while the app is open the handler you chose decides. iOS delivers these on a best-effort basis.

### Automated check

```sh
Example/SimulatorTests/run
```

Run from the repo root. It builds the app, creates a new simulator, allows notifications, sends pushes while the app is
open for each combination of handler and setting, and checks how many Notifications show and how often the handler ran.
It deletes the simulator afterwards and needs no server or Apple account.

The SDK never opens links. The example reads `deepLink` in its opened listener and shows it; a real app would navigate to a screen.

## Image and sound

On the **Local** tab, **Show with image and chime** shows a picture and plays the bundled `App/chime.caf`. To hear it on
a push, set the Notification's **Sound** to `chime.caf` in the Dashboard. A picture on a push needs a real device,
because the simulator does not run the extension.

## Local notifications with action buttons

On the **Local** tab, **Show with buttons** calls `presentLocalNotification` and **Schedule (10 s)** schedules the same
content. Long-press the banner to see the buttons. The event log shows `opened` with `action=start_quiz` or `action=later`.

## Detach a phone from your server

See what happens when your server removes a user's devices:

1. **Register**, then **Login** as `asha`.
2. Detach the user with a Secret API key:

   ```bash
   curl -X DELETE "$COMRAID_API/contacts/asha/endpoints" -H "Authorization: Bearer $COMRAID_API_KEY"
   ```

3. **Login** as `ravi`. It works without registering again: the SDK notices the old Subscription is gone and
   registers a fresh one. **Logout** works too, and so does closing and reopening the app. Nobody is logged back in as `asha`.

After reopening, the app still says it is logged in as `asha`: that is the example's own note, and the SDK does not
tell the app about a detach. **Save attribute** then fails until you log in again.

## Countdown and pinned

The app has the same tabs and buttons as the Android example. On iOS the countdown runs as a Live Activity (the
`CountdownWidget` extension draws it); pinned is ignored. With the **Right side** style the countdown rests at 00:00
and no second notification is posted. `alert-countdown-pinned.apns` carries both hints (made-up end times); with the
app in the foreground the log shows `countdownEndsAt` and `pinnedUntil`.

## Real APNs delivery

Needs a paid Apple Developer Program membership.

1. In `Config/Local.xcconfig` set `DEVELOPMENT_TEAM` to your Team ID. If `io.comraid.example.ios` is not available to your team, change the bundle IDs of both targets, and the App Group in both `.entitlements` files and `Shared/EventLog.swift`.
2. In the Apple Developer portal (or by letting Xcode's automatic signing do it), enable **Push Notifications** and the App Group for the app ID, and the App Group for the extension ID.
3. Create an APNs authentication key and download the `.p8` file (Apple offers the download once). Note its **Key ID** and your **Team ID**. Do not commit the key.
4. In the Dashboard, open **Push setup**, iOS, and save the `.p8` key, Key ID, Team ID and bundle ID `io.comraid.example.ios`. **Test credentials** checks them against Apple.
5. Set `COMRAID_API_BASE_URL` to an address the phone can reach. `localhost` is the phone itself; use your Mac's `.local` name or an `https` URL.
6. Run on a device, request permission, then send a Notification from the Dashboard.

Builds run from Xcode use the APNs sandbox. TestFlight and App Store builds use production, and need `aps-environment` set to `production` in the signed app (Xcode does this when you export for distribution). The SDK detects which one applies.
