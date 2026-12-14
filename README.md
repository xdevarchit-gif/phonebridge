# PhoneBridge — Android phone ↔ Mac

Calls, texts and notifications from an Android phone on a Mac, like iPhone + Mac.

| On the Mac | How it works |
|---|---|
| Incoming call banner with Answer / Decline, over every app | Phone reports call state; Mac sends answer / end back |
| Dial from keypad, contacts, call history or the menu bar | Phone places the call |
| Read and send SMS | Phone's SMS inbox is synced; phone sends the text |
| WhatsApp and other app notifications | Phone's notification access |
| Battery, charging, silent / vibrate status | Sent whenever it changes |
| Talk on the Mac's speaker and mic | Bluetooth hands-free (optional, see below) |

The two apps talk directly over your Wi-Fi. Nothing goes to any server. Everything is
encrypted (AES-256-GCM) with a key made from the pairing code.

## 1. Mac app

Needs macOS 13 or newer and Xcode (or `xcode-select --install`). Copy the `mac` folder to the Mac, then:

```bash
cd mac
chmod +x build.sh
./build.sh
```

Move `build/PhoneBridge.app` to Applications and open it. Allow **Local Network** and
**Notifications** when macOS asks. The app shows a pairing code like `ABCD-EFGH-JKLM`.

It keeps running in the menu bar after you close the window. Turn on
*Settings → Open PhoneBridge when I log in* so it is always on.

## 2. Android app

Install `dist/PhoneBridge-android.apk` (Android 10 or newer). With the phone on USB:

```bash
adb install dist/PhoneBridge-android.apk
```

Or copy the APK to the phone and open it. Then in the app:

1. Type the pairing code from the Mac and tap **Connect**.
2. Tap **Allow calls, SMS and contacts** and accept everything.
3. Tap **Allow notification access** and switch PhoneBridge on.
4. Tap **Keep running in background** and allow it.

If Android says a setting is restricted (happens when the APK was installed from a file):
Settings → Apps → PhoneBridge → ⋮ → **Allow restricted settings**, then try again.

On Xiaomi, Oppo, Vivo, Realme and OnePlus phones also turn on **Autostart** for PhoneBridge and
set its battery mode to **No restrictions**, or the phone will stop the app in the background.

Both devices must be on the same Wi-Fi. If the phone does not find the Mac, type the Mac's
address (shown in the Mac app's Settings) into the optional IP field.

## 3. Talking on the Mac (optional)

Android does not let an app read call audio, so voice goes over Bluetooth, the same way a car
kit works:

1. Pair the phone in the Mac's System Settings → Bluetooth.
2. In PhoneBridge on the Mac: Settings → Talk on the Mac → choose the phone.

Without this step you still answer, decline and dial from the Mac, and talk on the phone.

## Limits

- Works when phone and Mac are on the same Wi-Fi (not over mobile data).
- SMS only. RCS chats and MMS pictures are not synced.
- The Mac app has not been compiled or run yet; it was written on Windows. The Bluetooth
  call-audio part is the least certain piece.

## Rebuilding the Android app

Open the `android` folder in Android Studio, or run `./gradlew assembleDebug` inside it.


## Pairing with the QR code

Open PhoneBridge on the Mac: the Home page shows a QR code while no phone is connected (it is also in Settings). On the phone tap **Scan QR code** and point the camera at it. The code carries the pairing code and the Mac's addresses, so nothing has to be typed.

Two SIM cards: Mac → Settings → "SIM for calls and texts from the Mac" picks which SIM is used.
