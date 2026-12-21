# Command eval set

`commands.jsonl` is roadmap experiment **E1**: a shared yardstick for every way Just Say turns words into an action, from today's grammar to the Phase 2 planner. It's also one of the project's open assets; contributions are very welcome.

## Run it

```sh
Scripts/build.sh && .build/manual/debug/justsay-eval     # or: swift run justsay-eval
```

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
| `apps` | Installed apps the utterance may name. Optional. |
| `expect` | The correct action, below. |
| `tags` | `grammar`, `asr-noise`, `planner`, `no-action`, `consequential`, … |

Actions: `click 3`, `double-click 3`, `right-click 3`, `scroll down 3`, `open safari`, `type Exact text`, `press cmd+shift+t` (modifiers `ctrl`, `opt`, `shift`, `cmd`, `fn`, in any order), `show-numbers`, `hide-numbers`, `stop`, and `none` when the right answer is to do nothing.

The expected action is the **first step** the user wants, before the safety gate. Whether that step then needs confirmation is the policy's job, tested separately.

## Adding cases

Real misfires are the most valuable cases. If Just Say mis-heard or mis-clicked for you, add the line (with private details changed), run the eval, and open a pull request.
