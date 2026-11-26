# HappyCon

A tiny macOS menu-bar presentation clicker for a Bluetooth-paired Nintendo Switch Joy-Con. **Y = previous (Left Arrow), A = next (Right Arrow).** Any other button can be bound to a keyboard shortcut, including hold-to-talk shortcuts such as Wispr Flow's ⌃⌥. No third-party dependencies.

> **⚠️ Not extensively tested.** It may break in the middle of an important presentation. Keep a keyboard or a regular clicker within reach.
>
> **First-time use:** HappyCon needs macOS **Accessibility** permission to send arrow keys (step 4 below). After granting it, you may need to **quit and reopen the app** before slides start changing.
>
> **Something not working?** This is a small hobby project with no support. The code is short. Open the repo in your own coding agent (Claude Code, Cursor, etc.) and ask it to troubleshoot or adapt it for your setup.

## Build and run

Requires macOS 13+ and Apple's Xcode Command Line Tools (`xcode-select --install` if needed).

```sh
./scripts/build.sh
open dist/HappyCon.app
```

1. Connect your Joy-Con in **System Settings → Bluetooth**. Y/A are on the right Joy-Con.
2. Click **◀︎ ▶︎** in the Mac menu bar, choose **Set up slide clicker (Y ← / A →)…**, then press and release the printed **Y**, followed by **A**. The menu-bar text guides you. Setup does not send keys. Bindings are remembered across launches.
3. Choose **Test without sending keys**. Press each button, then open the menu to see the last action. Turn test mode off when finished.
4. Choose **Allow Accessibility…** and enable **HappyCon** in **System Settings → Privacy & Security → Accessibility**. If it is absent, use **+** to add `dist/HappyCon.app`.
5. Focus your presentation and start the slideshow. Y goes back; A goes forward.

Keys go to whichever app is frontmost. Use **Pause** or **Quit HappyCon** when finished. Hold a button for only one slide change; release and press again for another. The app does not start automatically at login.

## Custom bindings (e.g. Wispr Flow push-to-talk)

1. In the menu choose **Add binding…**, then press the Joy-Con button you want to use (for example the trigger).
   **R and ZR** (the top shoulder and trigger) aren't exposed by Apple's controller framework for a single Joy-Con, so HappyCon reads them from the raw Bluetooth input. This needs **Input Monitoring** permission: choose **Allow Input Monitoring…** in the menu, enable HappyCon, then quit and reopen the app.
2. A small window opens. Tick the modifiers (for Wispr Flow: **⌃ Control** and **⌥ Option**) and optionally pick a key. Nothing needs to be typed, so the app that owns the shortcut can't interfere.
3. Choose **Hold** (keys stay down while you hold the Joy-Con button, for push-to-talk) or **Tap** (one press each time). Modifier-only shortcuts suggest Hold. Click **Save**.
4. Each binding has a submenu: toggle **Hold while button is pressed**, **Change shortcut…** (reopens the window), or **Remove**.

Held keys are released automatically on pause, test mode, disconnect, sleep and quit. If the app is force-killed while holding, tap the same modifier keys on your keyboard to clear them. The menu-bar icon shows **◀︎ ● ▶︎** while keys are held.

Keep the app at a consistent location after granting permission. By default each rebuild is ad-hoc signed, which makes macOS forget Accessibility and Input Monitoring. To avoid that, run `./scripts/create-signing-cert.sh` once: it creates a self-signed "HappyCon Local Signing" certificate in your login keychain, and `build.sh` uses it automatically so permissions survive rebuilds. You can copy the app into Applications yourself before granting permission if preferred.

## Troubleshooting

- **Waiting for Joy-Con:** wake it, check Bluetooth says Connected, and reconnect it. Pairing alone does not mean it is currently connected. macOS must expose it through GameController.
- **Wrong buttons:** repeat setup using the printed labels. Apple uses standardized button identifiers and controller orientation or system remapping can affect their meaning. Learn them again after changing system mappings.
- **HC ⚠ / Accessibility required:** setup can read the controller without permission, but sending keys requires Accessibility. The menu now shows keyboard permission independently of setup.
- **Figma prototypes:** keyboard navigation must be enabled in the presentation viewer. See [Figma’s prototype guide](https://help.figma.com/hc/en-us/articles/360040318013-Play-your-prototypes).
- **No slide change:** inspect test mode first, turn it off, check Pause and Accessibility, and make sure the slideshow is frontmost. Apps must support Left/Right navigation.
- **Changed controller model:** bindings are scoped to the learned model. To reset everything, quit the app and run `defaults delete local.happycon.clicker`, then reopen and set up again.
- **Hold shortcut not recognised by the target app:** check it in test mode first. Some apps only accept shortcuts from a physical keyboard; switching the binding to tap may help for apps that toggle instead of push-to-talk.
- Only one matching Joy-Con is used at a time. Other connected gamepads are ignored. Background input is intentionally enabled; other controller-aware apps may also react.

Read-only diagnostics (waits five seconds and exits; no key output or permission prompt):

```sh
dist/HappyCon.app/Contents/MacOS/HappyCon --diagnose
```

## Development

```sh
CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache" \
SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache" \
swift test --disable-sandbox
```

See [SPEC.md](SPEC.md) for scope and acceptance checks. `InputState.swift` separates mapping and press-edge handling from the native app. Bindings are stored in the app's local UserDefaults. No network access or analytics.

Architecture: AppKit menu bar → GameController button events → learned bindings → CoreGraphics key-down/key-up (modifier keys posted as flagsChanged). Apple documents [background controller events](https://developer.apple.com/documentation/gamecontroller/gccontroller/shouldmonitorbackgroundevents) and [CoreGraphics events](https://developer.apple.com/documentation/coregraphics/cgevent). The native SDK headers document physical button names and remapping; learning avoids relying on their correspondence to Nintendo labels.
