# Roadmap

Week counts are estimates for a small team. We ship the fast, safe path first, add a model only where measurements show the fast path falls short, and build in the open throughout.

| Phase | Scope | Exit criteria | Status |
| --- | --- | --- | --- |
| **0. De-risk** | Permission probe (E3), planner evaluation (E1), Accessibility coverage census (E4), licence audit (E11), signing and notarization in CI | Permission path known, planner chosen, licences signed off | In progress |
| **1. Command mode** | Command bar, grammar, numbered overlay, safety gate, panic shortcut, action log, onboarding | Fixed commands run in under 300 ms with no model | **Done** |
| **1b. Voice** | Hold-to-talk, Parakeet speech-to-text on the Neural Engine, vocabulary biasing | p50 key-up to text under 250 ms | **Hold-to-talk, on-device Apple speech and vocabulary biasing done**; Parakeet engine next |
| ◆ **Public alpha** | Open repository, notarized download, published latency benchmark | Fresh-install onboarding passes on macOS 27.3 | |
| **2. Natural commands** | Local planner over the Accessibility tree, context pre-filled while speaking, published evaluation set | At least 90% correct on the eval set; p50 under 800 ms | **In progress**: Apple on-device model as default planner, menu commands, intent check, llama.cpp backend; multi-step requests (TaskSession). 74/77 on single-step seed cases, 11/18 on multi-step seed cases, p50 ~800 ms per step. Needs real recorded utterances and a stronger model option for multi-step |
| **3. Multi-step and vision** | Short plans with checks after each step, OCR and vision-model fallback, community red-team of the safety gate | Vision path under 5 s; zero unconfirmed consequential actions | |
| **4. Hands-free and 1.0** | Voice activity detection, end-of-turn detection, optional custom wake word, browser snapshots, fine-tuned small planner | Under one false trigger per day | |
| ◆ **Kreventis 1.0** | Public launch | | |
| **5. Beyond macOS** | Windows (UI Automation), Linux (AT-SPI) | Command-mode parity | Later |

## Experiments to run first

| # | Question | Decides |
| --- | --- | --- |
| E1 | How accurate is a small planner with thinking off, on 300–500 real and speech-to-text-noised commands? Harness and a 60-case seed set in [`Evals/`](Evals/README.md). The seed set was written alongside the grammar, so it is a regression check, not a measurement; E1 still needs real recorded utterances and a real model run. | Planner choice |
| E2 | Does the speech model on the Neural Engine slow down while the planner runs on the GPU? | Whether we can pipeline the two |
| E3 | On a fresh macOS 27.3 install, which permission allows reading the Accessibility tree, `AXPress` and posting events? (`justsay-probe`) | Onboarding design |
| E4 | How many actionable elements do the 30 most-used apps expose, with and without the Electron and Chromium flags? | Share of commands the fast paths cover |
| E5 | How long does pre-filling 300, 600 and 1,000 tokens of Accessibility context take, llama.cpp vs MLX? | Runtime |
| E11 | Exact licence of every model and library we ship or download | What can ship |

## Good first issues

- Add eval cases from real misfires to `Evals/commands.jsonl` (see `Evals/README.md`).
- Add more spoken shortcuts to `CommandGrammar.shortcuts`, with tests.
- Support "click the third link"-style ordinals in `NumberWords`.
- Make the protected-apps list editable in a Settings window.
- Show the last 20 actions from the action log in a window.
- Add VoiceOver labels and test the onboarding with VoiceOver.
- Localise the user-facing strings.
