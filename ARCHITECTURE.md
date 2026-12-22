# Architecture

Just Say turns an utterance into one safe action on the Mac. Every command, spoken or typed, takes the same path:

```
⌃⌥Space down ──► snapshot the front window (Accessibility tree → numbered elements)
             │   └─► vocabulary (labels, app names) → speech recognizer, mic already running
⌃⌥Space up ─►│ held ≥ 300 ms: final transcript · tapped: command bar for typing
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
| `JustSayVoice` | AVFoundation, Speech | The `Transcriber` protocol and `AppleSpeechTranscriber` (on-device `SFSpeechRecognizer`, audio streamed in while the key is held), `VoicePermissions`. |
| `JustSayPlanner` | Core, Foundation | `PlannerBackend` implementations. Today `LlamaServerBackend` (llama.cpp's server on loopback only, GBNF-constrained, thinking off) and `PlannerRunner`. |
| `JustSayEval` | Core, Planner | `justsay-eval`: scores the fast path and optionally a local planner on `Evals/commands.jsonl`. |
| `JustSayApp` | Core, AX, Voice, SwiftUI | Menu-bar app: `AppModel` (the command pipeline), command bar panel, numbered overlay, toasts, onboarding, global shortcuts. |
| `JustSayProbe` | AX | Read-only CLI that reports permissions and what the Accessibility tree exposes. Used for roadmap experiment E3. |

## Key decisions

**Accessibility tree first, pixels last.** `ScreenSnapshot` walks the focused window breadth-first, keeps interactive roles (plus web elements that expose `AXPress`), and numbers them in reading order. For Electron and Chromium apps it sets `AXManualAccessibility` and `AXEnhancedUserInterface`, since otherwise their trees are nearly empty. Screenshots and a vision model come in Phase 3, only for windows the tree can't describe.

**Snapshot at key-down.** The front window is read when the command bar opens, not after the user finishes, so that work is hidden behind the time spent speaking. Phase 2 will also pre-fill the planner's context at this moment.

**Element IDs, not coordinates.** Commands target `#12` or a label resolved to an element. The executor checks the element and prefers semantic actions (`AXPress`, focusing a field, opening an app) over synthetic mouse events. Raw coordinates are never used without confirmation.

**A non-activating command bar.** The bar is an `NSPanel` with `.nonactivatingPanel`, so the app you're working in stays frontmost. The bar hides before any action runs, so keystrokes land where you expect.

**One key: tap to type, hold to talk.** The microphone starts on key-down so the first word isn't clipped. A release within 300 ms (`TalkGesture`) throws the audio away and opens the command bar. A longer hold shows the listening pill and sends the final transcript through `AppModel.submit`, so spoken commands get exactly the same grammar, safety gate, confirmation and log as typed ones. The press logic is a pure state machine, `TalkKey` in JustSayCore, so taps, holds, a key-up that never arrives (listening stops after 30 s, and on sleep), panics mid-transcription and stale results are all unit-tested. Before a spoken command acts, Just Say waits for ⌃⌥ to come up, because a still-held ⌃ would turn a click into a right-click.

**Speech never leaves the Mac.** `AppleSpeechTranscriber` sets `requiresOnDeviceRecognition` and refuses to start if the on-device model for the language isn't installed, rather than falling back to Apple's servers. Recognition is biased with `contextualStrings` built by `Vocabulary` from the snapshot's labels and app names.

**Unsure speech is confirmed.** When the recognizer's confidence is below 0.45, `RiskPolicy.gateSpeech` turns an instant input or click into a confirmation. Looking and navigating stay instant.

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

- Accessibility (read the tree, perform AX actions) and posting events (synthetic input) are required. Microphone and Speech Recognition are asked for on the first hold of the talk key, never at launch.
- Accessibility APIs don't work in sandboxed apps, so Just Say ships outside the Mac App Store as a Developer ID-signed, notarized app with the Hardened Runtime.
- macOS ties permission grants to the code signature and bundle ID (`com.kreventis.justsay`). Neither may change between releases.
- macOS 27.3 splits control of other apps into a new "System & App Protection Override" setting. Which setting governs reading the tree is experiment E3 in the [roadmap](ROADMAP.md).

## Coming next

- **Parakeet (Phase 1b, second engine):** NVIDIA Parakeet TDT via FluidAudio on the Neural Engine, as a second `Transcriber`. It needs a SwiftPM dependency, so it lands once the project builds with full Xcode (the swiftc fallback in `Scripts/` can't resolve packages). Model weights are downloaded on first run, never committed. The menu shows the key-up-to-text latency of the last command for comparing engines.
- **Planner (Phase 2):** a small local model (Qwen3.5 2B/4B with thinking off, via llama.cpp or MLX), constrained to a one-line action such as `{"a":"click","id":42}`. The contract is already in `JustSayCore/Planner.swift`: the system prompt, a compact one-line-per-element user prompt with screen text sanitized so it can't fake a new section, the GBNF grammar, and `Planner.parse`, which refuses element numbers that weren't offered, unknown keys and over-long text. `IntentCheck` and `RiskPolicy.gatePlanned` turn a planned click or typing that the user's words don't support into a confirmation, which is the main defence against on-screen prompt injection. In the app the planner is Apple's on-device model (`AppleIntelligenceBackend`, FoundationModels with a dynamic generation schema, so no macros and no download) whenever Apple Intelligence is on. A llama.cpp server on loopback replaces it when `PlannerURL` is set, and `PlannerEnabled = NO` turns it off. It runs only for requests the grammar doesn't parse (and "open X" when no app is called X), with a 5 s limit, and the model is pre-warmed on talk-key down. Besides the window's elements, the planner sees the front app's menu commands (`MenuSnapshot`, numbered from 1001, Apple menu excluded), which is what makes it general: "make this bold", "export as PDF" and "new folder" are menu commands in any app. Menu commands are only ever chosen through Accessibility, never clicked at a point.

Requests can take several steps ("email Sam saying the invoice is attached"). `TaskSession` (Core, unit-tested) runs them: look at the screen, ask the planner for the next step with an "Already done" list, gate and act, wait 600 ms, look again. A run ends when the planner says `done` or `none`, or when it proposes a step already taken on the same screen, repeats an action that changed nothing, reaches 8 steps or 60 s, or when a different app comes to the front without Just Say opening or clicking into it. Any new command, the talk key, Stop or the panic key drops the rest. A step that needs confirming pauses the run and resumes it on yes.

The intent check is deliberately looser after step 1: a later click after a click, typing or opening an app need not match the user's words (step 2 of an email clicks "To", which nobody said), but the risk policy still confirms anything consequential ("Send", "Delete", "Pay"). After a key press or window step, which usually finishes a request, an unmentioned click asks first. Typed text and app launches stay held to the words on every step. Key presses on later steps are limited to keys the user named, focus keys (Tab, Escape, arrows), a short list of shortcuts that lose nothing (⌘F, ⌘L, ⌘T, ⌘N, ⌘R, ⌘[, ⌘], ⌘A, ⌘C, ⌘Z, ⌃Tab), and Return straight after typing into a search or address field (in a message field Return sends, so it asks). Paste is excluded so screen text can't steer the clipboard into a form. Its answer is resolved against the snapshot the prompt described, and dropped if the user pressed the talk key, typed another command, cancelled or paused in the meantime. Planned commands pass the speech gate, the intent check and the normal risk policy, and the raw answer and latency go into the action log. `justsay-probe --planner URL`, run from inside the bundle, checks that the app's network rules allow the request.
