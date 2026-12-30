# iMouse

Use your iPhone as a mouse for your Mac. An iPhone app sends your movements to a small Mac menu bar app over an encrypted wireless link. No account, server or internet connection is involved.

## Modes

| Mode | How it works |
|---|---|
| **Touchpad** | Swipe to move and tap to click. Two fingers scroll or right-click, and three switch spaces. Tap, then touch and move to drag. |
| **Air** | Point the top of the phone at the screen and tilt. Hold the pause pad to reposition. |
| **Desk** (experimental) | Lay the phone flat and slide it like a mouse. Lift it, or hold the pause pad, to reposition. |

Air and Desk have left and right buttons with a scroll strip between them. Tap the strip to middle-click. There is also a keyboard, Mac shortcuts, and media and slide controls.

**How Desk mode works:** the rear camera is against the desk, so the front camera watches the ceiling instead, like an optical mouse turned upside down. It needs some light and something to look at, such as a lamp or the edge of a wall. Images are processed on the phone and never stored or sent.

## Controls

- **On the iPhone:** in Air and Desk, the pause button at the top stops the cursor until you tap it again. The power button disconnects and reconnects, and the lock button locks your Mac. **Connect on open** is in Settings.
- **On the Mac:** choose **Ask before connecting** to approve your iPhone each time. Your iPhone can return within a minute without asking, unless you disconnected it from the Mac. **Keep Mac awake** applies while your iPhone is connected.

## Install

You need Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen), macOS 15 or later, and iOS 18 or later.

1. Create `Config/Local.xcconfig` containing `DEVELOPMENT_TEAM = <your Apple team ID>`. Git ignores this file.
2. Run `Scripts/install-mac.sh`. In the app, click **Allow Accessibility** and turn on iMouse under Accessibility.
3. Run `Scripts/install-iphone.sh "<your iPhone's name>"`. The phone needs Developer Mode turned on.
4. Open the iPhone app and scan the code shown on the Mac.

## Connection and security

- Both devices need Wi-Fi turned on, but they don't need to share a network. They can connect directly.
- The QR code holds a random 256-bit key used for TLS. Devices without it can't connect.
- **Unpair iPhone** on the Mac replaces the key, which locks out every phone paired before.

## Development

- `Packages/MouseCore`: wire protocol, encryption, gestures and motion tracking, with tests
- `iOS`: iPhone app
- `Mac`: menu bar app

Run the tests with:

```sh
cd Packages/MouseCore && swift test -c release -Xswiftc -enable-testing
```
