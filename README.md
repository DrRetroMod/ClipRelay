<h1 align="center"><img src="docs/icon.png" width="96" alt=""><br>ClipRelay</h1>

> [!CAUTION]
> **ClipRelay is retired and won't get any more updates. It has been succeeded by [DropRelay](https://github.com/DrRetroMod/DropRelay).**
>
> DropRelay is ClipRelay's successor, by the same author. It does everything ClipRelay does and adds:
> - files and folders, sent either way between your Mac and Android
> - copy a file on one device and paste it on the other
> - Bluetooth when there's no Wi-Fi
> - progress cards for big transfers
> - optional screenshot sending, using both screens on dual-screen handhelds like the AYN Thor
>
> ClipRelay won't update itself to DropRelay, because it's a separate app. To move over, install DropRelay on your Mac and Android device from [DropRelay's Releases](https://github.com/DrRetroMod/DropRelay/releases), pair them, then delete ClipRelay from both.
>
> This repository is archived: it stays up, read-only, for reference. DropRelay is free and open source under GPL-3.0.

Brings an Android device into your Apple clipboard. Copy on your Mac, iPhone or iPad and it's on the Android device's clipboard. Copy on the Android device and it's on all of them.

> [!WARNING]
> **ClipRelay is still in beta.** It works, but it could have bugs. It has been tested on a Mac and an Android emulator, on one screen and on two, but not yet on a real dual-screen handheld or with an iPhone.

> [!NOTE]
> **Written with AI, but with love and lots of testing.** ClipRelay's code is written with Claude, Anthropic's AI, and every feature is shaped and tried out by hand before it's released.

Your Mac is the bridge. iPhone and iPad copies already reach the Mac through Universal Clipboard. ClipRelay passes them on to Android, and sends Android copies back to the Mac, where Universal Clipboard takes them to the iPhone and iPad.

```
iPhone / iPad  ⇄  Universal Clipboard  ⇄  Mac (ClipRelay)  ⇄  your Wi-Fi  ⇄  Android (ClipRelay)
```

It's a sibling of [CoverRelay](https://github.com/DrRetroMod/CoverRelay): same look, works with a gamepad or touch, and on dual-screen handhelds like the AYN Thor it uses both screens.

## Install

Download both from [Releases](https://github.com/DrRetroMod/ClipRelay/releases).

**Mac** (macOS 14 or later): unzip the Mac download, move ClipRelay to Applications, then right-click it and choose **Open**. It isn't signed by a registered Apple developer, so macOS asks before opening it the first time. If macOS says it's damaged, run `xattr -dr com.apple.quarantine /Applications/ClipRelay.app` in Terminal, then open it again. It lives in the menu bar. The first time, it opens **Pair a device**. Turn on **Open at login** from the gear menu. macOS may ask whether ClipRelay can accept incoming connections: choose Allow.

**Android** (11 or later): download the APK on your device and open it.

## Updates

Both apps keep themselves up to date from Releases. Each checks every few hours and installs a newer version on its own. Updates are only installed if they're signed by the project: the Mac app checks each download against its own key, and Android checks that the new APK is signed by the same key as the app you have.

- **Mac:** the gear menu has **Update automatically**, **Include betas** and **Check for updates**. ClipRelay restarts by itself after an update. It needs to be in a folder you can write to, such as Applications.
- **Android:** **Options** has **Updates** (Automatic or Off), **Betas** (Include or Skip) and **Check now**. The first update asks you to allow ClipRelay to install apps and to confirm; later ones install without asking.
- **Betas** are test versions, published as pre-releases. A beta copy of ClipRelay includes them by default; turn **Include betas** off to wait for full releases.

## Pair

Both devices need to be on the same Wi-Fi.

- **No camera (like the Thor):** pick your Mac from the list. Both screens show a 6-digit code. If they match, click **Pair** on the Mac.
- **With a camera:** tap **Scan the code instead** and scan the code in the Mac's **Pair a device** window.
- **Mac not in the list?** Some networks block device discovery. Tap **Enter its address** and type the address shown at the bottom of **Pair a device**.

## Wi-Fi and Bluetooth

ClipRelay uses your Wi-Fi when it can, and Bluetooth when it can't: out of range of the network, on a different network, or on one that keeps devices apart. It goes back to Wi-Fi as soon as it can reach the Mac again. Bluetooth carries the same encrypted messages as Wi-Fi, only for devices already paired, and pairing itself always happens over Wi-Fi or the code.

- **Mac:** **Use Bluetooth too** in the gear menu (on by default). macOS asks once whether ClipRelay may use Bluetooth. A device on Bluetooth shows **Connected over Bluetooth**.
- **Android** (12 or later): **Options › Bluetooth backup**. The first time, tap **Allow nearby devices**. ClipRelay doesn't use your location.

Bluetooth is slower than Wi-Fi and reaches about a room or two, which is plenty for text. Apple's own Universal Clipboard works in a similar way: Bluetooth to notice a copy nearby, and a direct Wi-Fi link to carry it.

> [!NOTE]
> Bluetooth is new in this beta and hasn't been tried on a real Android device yet.

## Themes

There are five colour themes: Relay, Sunset, Grape, Mint and Mono. Each changes the colours, the logo and the app icon. On Android, open **Options › Theme**. On the Mac, open the gear menu and turn on **Theme colours**. The home screen or Finder may take a moment to show the new icon.

## Keeping it running on Android

ClipRelay runs in the background with a notification, so copies from your Apple devices keep arriving. Some handhelds, like the AYN Thor, close everything when you clear recent apps. Turn on **Options › Keep in background** and ClipRelay hides itself from recent apps when you leave it, so it can't be swiped away. Its notification always shows that it's running; tap it, or the app icon, to open ClipRelay. **Options › Battery** lets it run without Android's battery limits.

## Sending from Android

Copies from Apple devices always arrive on their own. Going the other way, Android only lets an app read the clipboard while it's on screen, so there are a few ways to send:

- **Y**, or **Send clipboard**, in the app
- **Send clipboard** in ClipRelay's notification
- The **Send clipboard** Quick Settings tile (add it from **Options**)
- **Share › Send to Mac**, or **Send to Mac** in the menu over selected text

To have copies go automatically, choose **Options › Send copies › Automatically** and grant two permissions once, from a computer with ADB:

```bash
adb shell pm grant app.cliprelay android.permission.READ_LOGS
```

```bash
adb shell appops set app.cliprelay SYSTEM_ALERT_WINDOW allow
```

```bash
adb shell am force-stop app.cliprelay
```

With those, ClipRelay notices each copy and opens for a split second to read it. Android may ask once whether it can read logs: choose Allow.

## Screens

- **One screen, portrait:** the latest copy above, the list below.
- **One screen, landscape:** side by side.
- **Two screens:** the latest copy, large, on the top screen; the list and buttons on the bottom one. Press **X** to swap them. To use one screen, go to **Options › Screens › One**.

Controls: **A** picks a copy and puts it on both clipboards, **Y** sends this device's clipboard, **X** swaps screens, **Start** opens Options, **B** goes back.

## Security

- **Encrypted end to end** with AES-256-GCM, using a key only your paired devices hold. Anything that can't prove it has the key is disconnected within 10 seconds, and nothing is sent to it.
- **Pairing by code can't be listened in on.** The devices agree on a secret with P-256 ECDH, and the 6-digit code comes from that secret. If anything sat in between, the codes wouldn't match. The sync key is then sent encrypted under that secret.
- **Old messages are refused,** so a recorded one can't be played back later. Each message is also applied only once.
- **Stays on your network.** It doesn't use any server or cloud.
- **Passwords aren't sent.** Copies that password managers mark as private are skipped. 1Password does, as do others that follow the nspasteboard.org convention.
- **Nothing copied is saved.** History is kept in memory only, and is gone when the app closes.
- **On Android,** the pairing is locked by Android Keystore and left out of backups. **On the Mac,** the key is in a file only your user account can read (`~/Library/Application Support/ClipRelay`).
- **Reset pairing** (Mac gear menu) makes a new key and disconnects every device.

## Battery and memory

Measured on a Pixel 8 emulator and this Mac:

| | Idle CPU | Memory |
|---|---|---|
| Android, in the background | 0% | about 26 MB |
| Mac menu bar app | 0% | about 33 MB |

The Android side waits on the connection and doesn't poll. It sends a small keep-alive every 30 seconds, and reconnects when the network changes. Allowing it unrestricted battery (**Options › Background**) stops some phones from closing it.

## Good to know

- iPhone and iPad copies reach Android only while the Mac is awake and nearby, because Universal Clipboard needs it.
- Text only, for now.
- Universal Clipboard forgets an item after about two minutes. ClipRelay sends it on the moment it arrives.

## Building

```bash
mac/build-app.sh
```

```bash
cd android && ./gradlew assembleRelease
```

The Mac app needs only the Xcode Command Line Tools. The Android app needs the Android SDK and JDK 17.

The Mac build signs its zip for the updater with a key in `~/.config/cliprelay/update.key`, made the first time by `mac/Tools/sign-update.swift`. To sign with a Developer ID and have Apple notarize the app, set `CLIPRELAY_SIGN_ID` and `CLIPRELAY_NOTARY_PROFILE` (see `mac/build-app.sh`).

## Licence

GPL-3.0. ClipRelay is written with Claude, Anthropic's AI, with love and lots of testing.
