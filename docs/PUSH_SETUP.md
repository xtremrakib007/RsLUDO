# Friends' invites on the phone (push notifications)

A friend taps **INVITE** next to someone who is offline. The server asks Firebase Cloud
Messaging (FCM) to reach their phone, the phone shows "Rakib invited you", and a tap opens
the room. Android app only; the web game and iPhones do not get them.

Until both steps below are done the app and the server leave all of this off.

## 1. The app's details (public)

1. Open the [Firebase console](https://console.firebase.google.com/) and the project
   `report-95401783` (the one Google sign-in uses).
2. **Project settings > General > Your apps > Add app > Android**. Package name
   `com.rssmart.rsludo`, then **Register app**. Skip the other steps.
3. Do the same with the package name `com.rsludo.game.debug` (the test APK).
4. Download **google-services.json** from either app. It lists both.
5. `tools/set_firebase_android.py google-services.json` writes the details into
   `addons/rsludo_ads/android/src/{debug,release}/res/values/firebase.xml`; commit those.

These values are in every installed app, so they are not secret.

## 2. The server's key (secret)

1. In the [Google Cloud console](https://console.cloud.google.com/iam-admin/serviceaccounts?project=report-95401783):
   **Create service account**, name `rsludo-push`, role **Firebase Cloud Messaging API Admin**.
   This role can send messages and nothing else.
2. Open it, **Keys > Add key > Create new key > JSON**. A file is downloaded.
3. GitHub repository > **Settings > Secrets and variables > Actions > New repository secret**:
   name `FIREBASE_SERVICE_ACCOUNT`, value the whole text of that file.
4. Delete the downloaded file. Never paste it into chat or into the code.
5. **Actions > Deploy online server > Run workflow**. `/health` on the server then says
   `"phone_invites": true`.

## How it works

- `scripts/net/invite_alerts.gd` (autoload `InviteAlerts`): the switch in
  Settings, and telling the server this phone's token (`PUSH_ON`,
  `PUSH_OFF`). Invites are on from the start; Android 13 and newer ask the player once, on
  Home (`Reminders.ask_first`), and that answer counts for reminders and invites.
- `addons/rsludo_ads/android/src/main/java/com/rsludo/push`: the permission, the token and
  the notification. The words come from the game, in the player's language. Nothing is shown
  while the game is on the screen, because it shows the invite itself.
- `server/src/push.js`: phones are kept on the account, five at most, and forgotten after
  signing out, turning it off, deleting the account, uninstalling, or 60 days away.
- Only friends can send one: once a minute and six an hour to the same friend, and nobody
  gets more than 20 an hour. An invite that cannot be delivered in 10 minutes is dropped.
