# Architecture

Just Say turns an utterance into one safe action on the Mac. Every command, typed today and spoken from the next release, takes the same path:

```
⌃⌥Space ──► snapshot the front window (Accessibility tree → numbered elements)
             │
utterance ──►│ CommandGrammar ──► recognised? ──no──► (Phase 2) local planner picks an element ID
             │        │yes
             │        ▼
             │ ElementMatcher: resolve "12" or "Send" against the snapshot
             │        ▼
             │ RiskPolicy: allow · confirm · deny
             │        ▼
             │ Executor: AXPress / NSWorkspace / CGEvent
             ▼        ▼
            ActionLog (local, append-only)
```

## Modules

| Module | Depends on | Responsibility |
| --- | --- | --- |
| `JustSayCore` | Foundation only | `Command` vocabulary, `CommandGrammar`, `ElementMatcher`, `RiskPolicy`, `ActionLog`. No UI and no system access, so it is fully unit-tested. |
| `JustSayAX` | Core, AppKit, ApplicationServices | `ScreenSnapshot` (numbered interactive elements of the front window), `Executor` (click, type, scroll, keys, open apps), `Permissions`. |
| `JustSayApp` | Core, AX, SwiftUI | Menu-bar app: `AppModel` (the command pipeline), command bar panel, numbered overlay, toasts, onboarding, global shortcuts. |
| `JustSayProbe` | AX | Read-only CLI that reports permissions and what the Accessibility tree exposes. Used for roadmap experiment E3. |

## Key decisions

**Accessibility tree first, pixels last.** `ScreenSnapshot` walks the focused window breadth-first, keeps interactive roles (plus web elements that expose `AXPress`), and numbers them in reading order. For Electron and Chromium apps it sets `AXManualAccessibility` and `AXEnhancedUserInterface`, since otherwise their trees are nearly empty. Screenshots and a vision model come in Phase 3, only for windows the tree can't describe.

**Snapshot at key-down.** The front window is read when the command bar opens, not after the user finishes, so that work is hidden behind the time spent speaking. Phase 2 will also pre-fill the planner's context at this moment.

**Element IDs, not coordinates.** Commands target `#12` or a label resolved to an element. The executor checks the element and prefers semantic actions (`AXPress`, focusing a field, opening an app) over synthetic mouse events. Raw coordinates are never used without confirmation.

**A non-activating command bar.** The bar is an `NSPanel` with `.nonactivatingPanel`, so the app you're working in stays frontmost. The bar hides before any action runs, so keystrokes land where you expect.

**Global shortcuts via Carbon `RegisterEventHotKey`.** It reports key-down and key-up (hold-to-talk needs both) and requires no Input Monitoring permission.

**Safety is a pure function.** `RiskPolicy.evaluate` takes the command, the resolved target, the focused element and the front app, and returns `allow(tier)`, `confirm(reason)` or `deny(reason)`. Tiers:

| Tier | Examples | Gate |
| --- | --- | --- |
| 0 Read | show numbers, stop | runs |
| 1 Navigate | scroll, open or switch app | runs |
| 2 Input | type, ordinary clicks, most shortcuts | runs |
| 3 Consequential | labels such as Send, Delete, Pay, Submit; ⌘Q; unresolved targets | asks first |
| Denied | protected apps (Terminal, password managers, System Settings); password fields | refuses, with a reason |

On-screen text is treated as data, never as instructions. When the planner arrives, any action the user's words did not imply escalates to tier 3.

**Local, append-only log.** `~/Library/Application Support/Just Say/actions.jsonl` records the utterance, command, decision and outcome for every action. It never leaves the Mac.

## Coordinates

Accessibility frames and `CGEvent` both use global coordinates with the origin at the top-left of the primary display. AppKit windows use bottom-left origins, so the overlay converts per screen (see `OverlayController.show`).

## Permissions and distribution

- Accessibility (read the tree, perform AX actions) and posting events (synthetic input) are required. The microphone is needed from the voice release on.
- Accessibility APIs don't work in sandboxed apps, so Just Say ships outside the Mac App Store as a Developer ID-signed, notarized app with the Hardened Runtime.
- macOS ties permission grants to the code signature and bundle ID (`com.kreventis.justsay`). Neither may change between releases.
- macOS 27.3 splits control of other apps into a new "System & App Protection Override" setting. Which setting governs reading the tree is experiment E3 in the [roadmap](ROADMAP.md).

## Coming next

- **Voice (Phase 1b):** push-to-talk on ⌃⌥Space through `AVAudioEngine` at 16 kHz mono, then NVIDIA Parakeet TDT via FluidAudio on the Neural Engine. Each utterance is transcribed in one pass after key-up, with vocabulary biased by on-screen labels and app names. Model weights are downloaded on first run, never committed.
- **Planner (Phase 2):** a small local model (Qwen3.5 2B/4B with thinking off, via llama.cpp or MLX), constrained to a one-line action such as `{"a":"click","id":42}`.
