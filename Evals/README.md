# Command eval set

`commands.jsonl` is the harness for roadmap experiment **E1**: a shared yardstick for every way Just Say turns words into an action, from today's grammar to the Phase 2 planner. It's also one of the project's open assets; contributions are very welcome.

The current 60 cases are a **seed set**, written by the maintainers alongside the grammar. The fast path passing them is a regression check, not evidence of real-world accuracy. Real numbers need real recorded utterances from many people, which is where contributions help most.

## Run it

```sh
Scripts/build.sh && .build/manual/debug/justsay-eval     # or: swift run justsay-eval
```

To score Apple's on-device model (Apple Intelligence must be on; nothing to download):

```sh
.build/manual/debug/justsay-eval --planner apple
```

### Results so far

| Date | Setup | Correct | Wrong (all stopped by the intent check) | Planner p50 / p90 |
| --- | --- | --- | --- | --- |
| 2026-12-22 | Fast path + Apple on-device model, M4 16 GB, macOS 27.2.1, 77 seed cases | 75 (97.4%) | 2 | 825 / 1,014 ms |
| 2026-12-22 | Same model with the multi-step prompt, 95 cases | 85 (89.5%): single-step 74/77, multi-step 11/18 (stopping after a finished step 4/6) | 9; the intent check asks before 4, the app's later-step rule before 2 more, "Send" is confirmed by the risk policy, 2 run (a click on a search result, typing before clicking the address bar) | 774 / 961 ms |

These are seed cases written by the maintainers, so treat the number as a sanity check, not a benchmark.

To score a local model, start a llama.cpp server and point the eval at it. The fast path runs first and the model gets what it defers; `--planner-only` sends every case to the model:

```sh
llama-server -m Qwen3.5-4B-Q4_K_M.gguf --port 8080
.build/manual/debug/justsay-eval --planner http://127.0.0.1:8080
```

Only loopback addresses are accepted. Requests use the planner's GBNF grammar and turn thinking off, and the report adds the model's p50/p90 latency and how many wrong answers the intent check would have stopped for confirmation.

It prints how many cases the predictor got right, how many it **deferred** (no action, so the planner would take them) and how many it got **wrong** (acted, but not as expected). It exits with status 1 on any wrong action, and the unit tests enforce the same rule: deferring is fine, doing the wrong thing is not.

## Format

One JSON object per line. Lines starting with `//` are comments.

```json
{"id":"n-sand","utterance":"click sand","screen":["Archive","Delete","Reply","Send"],"apps":["Safari"],"expect":"click 4","tags":["asr-noise","consequential"]}
```

| Field | Meaning |
| --- | --- |
| `id` | Unique. Prefix by kind: `g-` grammar, `n-` speech-recognition noise, `p-` needs the planner, `x-` must not act. |
| `utterance` | What the speech recognizer produced, slips included. |
| `screen` | Labels of the clickable elements, numbered from 1 in order, like the overlay. |
| `menu` | The front app's menu commands as `Menu › Item`, numbered from 1001. Optional; only the planner sees them. |
| `apps` | Installed apps the utterance may name. Optional. |
| `also` | Other answers that are just as right. Optional. |
| `history` | Steps already taken in a multi-step request (`Clicked “New Message”`, `Typed “sam”`). Optional; such cases go straight to the planner. |
| `expect` | The correct action, below. |
| `tags` | `grammar`, `asr-noise`, `planner`, `no-action`, `consequential`, … |

Actions: `click 3`, `double-click 3`, `right-click 3`, `scroll down 3`, `open safari`, `type Exact text`, `press cmd+shift+t` (modifiers `ctrl`, `opt`, `shift`, `cmd`, `fn`, in any order), `window maximize` (also `minimize`, `full-screen`, `left-half`, `right-half`, `center`), `show-numbers`, `hide-numbers`, `stop`, and `none` when the right answer is to do nothing.

The expected action is the **first step** the user wants, before the safety gate. Whether that step then needs confirmation is the policy's job, tested separately.

## Adding cases

Real misfires are the most valuable cases. If Just Say mis-heard or mis-clicked for you, add the line (with private details changed), run the eval, and open a pull request.
