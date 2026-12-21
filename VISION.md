# Vision

## The one-line version

**Your Mac should do what you say, instantly, privately and safely, without you learning a single command.**

## The problem

Talking to a computer is still either too rigid or too risky.

- **Fixed voice commands** (Voice Control, Talon, Windows Voice Access) are local and fast, but you have to memorise a grammar.
- **Cloud computer-use agents** understand plain language, but they are slow, cost $20–100+ a month, and send pictures of your screen to someone else's server.
- **Dictation apps** have polished push-to-talk, but they only type text. They can't click anything.

Nobody yet offers natural-language control that is on-device, sub-second and trustworthy. Just Say aims to.

## What we believe

1. **Most commands don't need AI.** “Scroll down”, “open Slack” and “click 12” are solved problems. Answer them in milliseconds with plain code, and save the model for what needs it.
2. **Structure beats pixels.** macOS already knows every button on screen through its accessibility tree. Read that first. Looking at screenshots is a slow, last-resort fallback.
3. **Privacy is an architecture, not a setting.** If there is no code path that sends data off the Mac, nobody has to trust a toggle. Anyone can check this in the source.
4. **Safety lives in readable code.** A small local model has no vendor watching over it, so the safety rules must be explicit, tested and auditable: confirm before consequential actions, protect sensitive apps, never touch passwords, and log everything locally.
5. **It should feel native.** It should feel like it shipped with macOS: quiet, fast, and respectful of the Human Interface Guidelines, Dynamic Type, Reduce Motion and VoiceOver.

## Who it's for

- People who would rather say it than hunt for it: power users, writers, developers.
- People for whom the mouse and keyboard are hard to use. Voice control is an accessibility tool first, and we build it to that standard.
- Teams who want local AI they can audit before they trust it.

## What it is not

- Not a chatbot. Just Say acts, briefly confirms, and gets out of the way.
- Not a cloud service. There is no account and no server.
- Not an autonomous agent that runs off on its own. Every action comes from something you said, and anything consequential waits for your “yes”.

## How we'll know it's working

| Measure | Target |
| --- | --- |
| Key-up to action, fixed commands | under 300 ms |
| Key-up to action, natural commands | under 800 ms |
| Correct action on our open evaluation set | at least 90% |
| Unconfirmed consequential actions | zero |
| Bytes sent off the Mac by default | zero |

## Design language

- **Clarity:** one command bar, plain words, numbers you can say.
- **Deference:** no Dock icon, no windows unless needed, out of the way once the job is done.
- **Feedback:** every action is acknowledged within 100 ms, and every refusal explains itself in a sentence.
- **Restraint:** one accent colour, SF Symbols, system materials, motion only to show change, and none when Reduce Motion is on.
