<div align="center">

# Just Say

**Say what you want. Your Mac does it.**

Just Say is an open-source, on-device voice controller for macOS.
It reads what's on your screen, understands short commands, and clicks, types and scrolls for you.
Nothing you say, type or see ever leaves your Mac.

[Vision](VISION.md) · [Architecture](ARCHITECTURE.md) · [Roadmap](ROADMAP.md) · [Contributing](CONTRIBUTING.md)

</div>

---

> **Status: early development (0.2, voice command mode).** Hold to talk with Apple's on-device speech recognizer, or tap to type.
> NVIDIA Parakeet on the Neural Engine is the next speech engine. See the [roadmap](ROADMAP.md).

## What it does

**Hold ⌃⌥Space** anywhere and say what you want, then let go. **Tap** it instead to type the command.

| Say | Just Say |
| --- | --- |
| `show numbers` | Puts a number on every button, link and field in the front window |
| `click 12` · `twelve` | Clicks number 12 |
| `click Send` | Finds the element labelled “Send”, then **asks before clicking**, because sending is hard to undo |
| `open Safari` · `switch to Slack` | Opens or switches apps |
| `scroll down a lot` | Scrolls the front window |
| `type see you at 5` | Types the text exactly as said |
| `press command shift t` · `undo` · `copy` | Presses keys and common shortcuts |
| `maximize this window` · `minimize` · `full screen` · `snap left` | Arranges the front window |
| `stop` | Stops and clears everything |

If Just Say isn't sure it heard you right, it asks before typing or clicking anything. Speech is recognized on your Mac only; Just Say refuses to listen rather than fall back to a server.

**Anything else** (“make this bold”, “export this as a PDF”, “create a new folder”, “reply to this”) goes to Apple's on-device model when Apple Intelligence is on. It reads the window and the app's menus and works step by step, looking at the screen again after each action, up to 8 steps. Just Say asks first whenever an action doesn't clearly follow from what you said, before clicking anything that looks like it sends, deletes or pays, and before pressing Return anywhere but a search or address field. Nothing is downloaded and nothing leaves your Mac.

**⌃⌥N** toggles the numbers. **⌃⌥Esc** is the panic button: it cancels everything and pauses Just Say until you resume.

## Principles

- **Private by construction.** Everything runs on your Mac. There is no cloud code path to switch on.
- **Fast first.** Common commands skip AI entirely and run in milliseconds. A small local model handles the rest, and reading pixels is the last resort.
- **Safe by default.** Anything that sends, deletes, pays or submits asks first. Terminal, password managers and System Settings are off-limits by default. Just Say never types into password fields. Every action is written to a local log.
- **Native.** Swift, SwiftUI and the macOS Accessibility APIs, following Apple's Human Interface Guidelines.

## Build and run

Requirements: an Apple silicon Mac. Building needs the macOS 26 SDK (Xcode 26 or its Command Line Tools), because the planner uses Apple's Foundation Models framework. Just Say runs on macOS 15 or later; requests beyond the built-in commands need macOS 26 with Apple Intelligence turned on.

```sh
git clone https://github.com/kreventis/just-say.git
cd just-say
Scripts/test.sh                 # unit tests
Scripts/bundle.sh               # builds and signs "dist/Just Say.app"
open "dist/Just Say.app"
```

You can also open `Package.swift` in Xcode.

On first launch Just Say explains and asks for two permissions: reading the screen (Accessibility) and controlling the mouse and keyboard.
macOS remembers these by code signature, so sign every build with the same identity or you'll be asked again after each rebuild:

```sh
security find-identity -v -p codesigning           # list your identities
JUSTSAY_SIGN_IDENTITY="Apple Development: …" Scripts/bundle.sh
```

`justsay-probe`, bundled inside the app, prints which permissions the app has and what it can read from the front window. It only reads and never acts.

## Project layout

```
Sources/
  JustSayCore/    Pure Swift: command grammar, element matching, safety policy, action log (unit-tested)
  JustSayAX/      macOS Accessibility: numbered screen snapshots, clicking, typing, scrolling, permissions
  JustSayVoice/   Push-to-talk speech-to-text behind a Transcriber protocol (on-device only)
  JustSayApp/     The menu-bar app: command bar, hold-to-talk, numbered overlay, onboarding
  JustSayProbe/   Read-only permissions probe
  JustSayEval/    Scores the grammar (later the planner) on the eval set
Tests/            Swift Testing suites for JustSayCore
Evals/            Command eval set (JSON Lines) scored by justsay-eval
Scripts/          build, test and bundle scripts
```

New here? Start with `Sources/JustSayCore`. It has no UI, runs anywhere and is fully covered by tests.

## Contributing

This is a young project and a friendly place for first contributions. Read [CONTRIBUTING.md](CONTRIBUTING.md) to get set up, and look for issues labelled `good first issue`.
Please follow the [Code of Conduct](CODE_OF_CONDUCT.md). Report security problems privately, as described in [SECURITY.md](SECURITY.md).

## Acknowledgements

Just Say is started and maintained by [Kreventis](https://kreventis.com).
Design decisions are recorded as reusable skills in Kreventis SkillMesh while we build.
Third-party models and libraries are credited in [NOTICE](NOTICE).

## License

[Apache License 2.0](LICENSE). Copyright © 2026 Kreventis and Just Say contributors.
