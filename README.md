# Hotspot Drop

Sends files between an iPhone and an Android phone over Wi-Fi. The Android phone runs a small
server and shows a QR code; the iPhone uses a page in Safari and installs nothing.
A Mac, an iPhone and another Android phone can use the app instead of the page.

## Not yet confirmed

1. Whether Safari can reach a phone that has joined that same iPhone's hotspot.
2. The speed between real phones. The goal is 1 GB in 30 seconds, about 34 MB/s.
3. The Android app runs on a vivo V2030 (Android 12). It received a 42 MB PDF from Safari on a Mac over shared Wi-Fi, with long pauses whose cause is not confirmed.
4. Receiving continues in the background on Android (`DropService.kt`), with a notification. It stops after 5 idle minutes. A real transfer in the background is not tested yet. An iPhone suspends Safari in the background, so the page there must stay open. Only an iPhone app could change that.

## Connecting

Nothing is saved between connections. `core/Door.kt` holds the rules:

1. New connection on the phone makes a random link. It closes after 5 minutes, or once it has been used.
2. The other device opens it and taps Connect. The phone then shows a 4-digit number, which it never sends.
3. Typing that number on the other device lets in that one browser. Three wrong tries, 2 minutes or Decline end the request. The link alone gives no access, and only one device can be connected.
4. Disconnect works on both sides. Closing the app also ends the connection, unless a file is still moving. Leaving the app for the home screen does not, so that transfers can continue; an idle connection then ends after 5 minutes.

## Finding a phone in the app

While the phone shows a link, the app on another device lists it: Receive on Android, the first screen on Mac and iPhone.
The app asks the network, and `core/Beacon.kt` answers with the phone's name and link, only then and only to private
addresses. So anyone on that Wi-Fi can see the link in that time, but the number is still needed. The rules above stay the same.

- Android and Mac ask everyone at once (`lib/guest/nearby.dart`). iOS needs Apple's permission for that, so the iPhone asks each address by itself (`Seeker` in `AppDelegate.swift`).
- Some networks don't pass this on. Scanning the code inside the app, or typing the address, works there too.
- On Android, the page opens the app by itself when it is installed, as after scanning the code with the camera. On an iPhone it takes a tap on Open in the Hotspot Drop app.

## Test 1: can Safari reach the hotspot guest?

A laptop can stand in for the Android phone:

1. iPhone: Settings, Personal Hotspot. Turn on Allow Others to Join, turn off Maximize Compatibility.
2. Join that hotspot from the laptop.
3. Run `powershell -ExecutionPolicy Bypass -File tools\laptop\test.ps1`
4. Open the printed address in Safari. `REACHED` appears here if it works.
5. To go on, tap Connect in Safari, then type the `allow` line shown in the terminal.

Then repeat it with the Android app, which is the result that counts. If it fails, use the app
unchanged with both phones on one 5 GHz Wi-Fi, then with the Android phone's own hotspot.

## The Mac app

It connects with the address and the number that the phone shows, sends files dropped on its window, and saves
what the phone offers in Downloads, Hotspot Drop. It speaks the same requests as the web page.

Every push builds it on one of GitHub's Macs (`.github/workflows/mac.yml`). Get it from the run's page on GitHub,
under Artifacts. It is not signed with an Apple developer certificate, so macOS asks before it opens the first time.
On a Mac with Xcode: `flutter build macos --release`

- `lib/guest/phone_link.dart`: the connection, sending and receiving. `lib/guest/guest_screen.dart`: the window. Both are shared with the iPhone app.
- `macos/Runner/MainFlutterWindow.swift`: choosing, dropping, opening and picturing files.
- `test/phone_link_test.dart` runs it against the phone's server. It needs `build/laptop/drop.jar`, and is skipped without.

## The iPhone app

It lists Android phones that show a link, or scans the code. It sends photos or files, and keeps what arrives in the Files app under
On My iPhone, Hotspot Drop. iOS pauses it about half a minute after you leave it, and it goes on when you return.
Installing it needs a Mac with Xcode and Flutter: open `ios/Runner.xcworkspace`, choose your own team under
Signing & Capabilities, and run it. With a free Apple ID it works for 7 days at a time.

- `ios/Runner/AppDelegate.swift`: the scanner, choosing, opening and picturing files. `Seeker` finds phones.
- `tools/test/beacon.py` plays the phone when GitHub opens the app in a simulator.

## Layout

- `android/app/src/main/kotlin/dev/hotspotdrop/core`: the server. No Android code, so it runs on a computer.
- `android/app/src/main/kotlin/dev/hotspotdrop/hotspot_drop`: Android storage, file picker and Flutter bridge.
- `android/app/src/main/assets/index.html`: the Safari page.
- `lib/scene.dart`: what the drawing shows and how it moves. `lib/drawing.dart`: the line drawings. `lib/home_screen.dart`: the one screen.
- The page holds the same drawing in JavaScript, so a change to one belongs in the other. `design/MOTION.md` says what each movement means.

## Build

    powershell -ExecutionPolicy Bypass -File tools\build-apk.ps1

The app is written to `build/app/outputs/flutter-apk/app-release.apk`. It is signed with a debug key, for testing only.

## Checks

    powershell -ExecutionPolicy Bypass -File tools\laptop\build.ps1
    node --test tools/test/server.test.mjs
    node tools/test/page.mjs iphone
    node tools/test/page.mjs mac
    E:\dev-tools\flutter\bin\flutter test

## Known limits

- Safari pauses the page when the iPhone locks or switches apps. It continues on return.
- After a page reload the iPhone must choose the same file again; only missing pieces are sent.
- Safari on a Mac was seen to never pass on the phone's answer to a piece, though the piece had arrived. The cause is not known. The page also asks the phone what it has, and goes on from that. `node tools/test/page.mjs deaf` imitates this, and `stall` a connection that goes silent.
- Downloads on the iPhone go to Files, not Photos.
- The connection is plain HTTP. Approval decides who may connect, but does not encrypt the files: that is left to the Wi-Fi. Use a hotspot or a Wi-Fi you trust.
