# HappyCon specification

## Goal
Use a Bluetooth-paired original Nintendo Switch Joy-Con (R) as a presentation clicker on macOS 13 or later. Y sends Left Arrow (previous); A sends Right Arrow (next). The final sentence of the request reverses the order; this implementation follows the first explicit pairing. Bindings can be swapped through setup.

## Behavior
- A menu-bar app runs while the presentation is foregrounded.
- First-time setup captures Y, then A, and remembers the controller model and button identifiers locally.
- Each new press sends exactly one complete key-down/key-up pair. Holding a button does not repeat.
- Only the selected controller model and configured buttons produce keys. Other inputs are ignored.
- Disconnecting and reconnecting automatically restores listening. No key remains held.
- Pause and test mode are available in the menu. Test mode displays actions without sending keys.
- Setup consumes inputs without sending keys. The two bindings must differ.
- Missing Accessibility permission is visible and blocks key output, but not setup or testing.
- Custom bindings: any learned button can map to a keyboard shortcut chosen in a click-only editor (modifier checkboxes, key menu) (optional modifiers plus an optional key; modifier-only such as ⌃⌥ is allowed). One binding per button; re-binding replaces it.
- Each binding is tap (one complete press per button press) or hold (keys down while the button is held, released on button release). Modifier-only shortcuts default to hold for push-to-talk tools such as Wispr Flow.
- Held keys are released on pause, test mode, setup, binding edits, disconnect, sleep and quit.
- Version 0.1 Y/A mappings migrate automatically to bindings.

## Implementation choice
Swift, AppKit, Apple's GameController framework, and CoreGraphics. No third-party dependencies, driver, web server, or polling of input. Background controller events are intentional for a presentation utility. A standard .app bundle provides a stable permission target. Build locally using Xcode Command Line Tools.

Button learning avoids assuming that Apple's standardized A/B/X/Y names match the labels or orientation of a single Joy-Con. Saved mappings are scoped to the reported controller model; only one matching connected device is used at a time. macOS controller remapping changes may require setup again.

## Acceptance
1. Build and automated input-state tests pass.
2. With a connected Joy-Con, setup captures Y then A and survives restart.
3. In test mode, Y shows previous and A next; holding either produces one action.
4. Grant Accessibility, focus a presentation, and verify one slide per press.
5. Pause prevents output; reconnect restores operation.

Hardware acceptance (2–5) requires the user's physical button presses and macOS permission approval. A diagnostic command reports framework-visible controllers without sending keys.

## Later
Per-app profiles, launch at login, mouse actions. Not included in this version.

## Validation on this Mac
- macOS 15.6.1, Apple Silicon, Swift 6.0.0.
- Release build, bundle plist validation, and code-signature verification passed.
- Nine automated tests passed: press/release edges, reset, profile persistence and editing, legacy migration, tap/hold key event ordering and flags, key names.
- Desktop diagnostics detected one `Joy-Con (R)` with product category `Nintendo Switch Joy-Con (R)` and its button inputs.
- Physical button calibration, foreground presentation output and hold-to-talk with Wispr Flow remain to be verified by the user.
