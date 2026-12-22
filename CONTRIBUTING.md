# Contributing to Just Say

Thanks for helping. Whether this is your first open-source contribution or your five-hundredth, you're welcome here.

## Ways to help

- **Try it and report what breaks.** Which app, which command, what happened. Bug reports with steps to reproduce are gold.
- **Pick a `good first issue`.** They are small, well-scoped and usually live in `JustSayCore`, which needs no permissions to work on.
- **Grow the eval set.** Add a line to `Evals/commands.jsonl` for anything Just Say mis-heard or mis-clicked. No Swift needed; see `Evals/README.md`.
- **Improve the docs.** If something confused you, it will confuse the next person too.
- **Propose a feature.** Open an issue first so we can agree on the shape before you write code.

## Getting set up

```sh
git clone https://github.com/kreventis/just-say.git
cd just-say
Scripts/test.sh          # should end with "Test run with … passed"
Scripts/bundle.sh debug  # builds dist/Just Say.app
```

You can also open `Package.swift` in Xcode 16 or later.

Tips:

- Sign builds with one stable identity (`JUSTSAY_SIGN_IDENTITY`), or macOS will ask for permissions after every rebuild. See the README.
- `dist/Just Say.app/Contents/MacOS/justsay-probe` shows what the Accessibility tree exposes for the front app. It's handy when a click doesn't land.
- The action log is at `~/Library/Application Support/Just Say/actions.jsonl`.

## Making a change

1. Fork the repository and create a branch: `git checkout -b fix/clicks-in-mail`.
2. Keep the change focused: one fix or feature per pull request.
3. Add or update tests. Anything in `JustSayCore` should have a Swift Testing test.
4. Run `Scripts/test.sh` and make sure it passes.
5. Commit with a sign-off (see below) and open a pull request using the template.

### Code style

- Swift 6 with strict concurrency. UI and Accessibility code is `@MainActor`.
- Follow the [Swift API Design Guidelines](https://www.swift.org/documentation/api-design-guidelines/).
- User-facing text: short, plain, no blame ("Couldn't find “Send” in this window", not "Error: element not found").
- UI follows Apple's Human Interface Guidelines: SF Symbols, system colours and materials, support for Dynamic Type, Reduce Motion and VoiceOver.
- Safety changes (`RiskPolicy`, `Executor`) need a test that shows the new behaviour, and a reviewer from the maintainers.

## Sign your work (DCO)

We use the [Developer Certificate of Origin](https://developercertificate.org/) instead of a CLA. By signing off a commit, you certify that you wrote it or otherwise have the right to submit it under the project's license (Apache-2.0).

Add a sign-off line to every commit with `-s`:

```sh
git commit -s -m "Add ordinals to the command grammar"
```

This appends `Signed-off-by: Your Name <you@example.com>`, using your git `user.name` and `user.email`. Pull requests with unsigned commits can't be merged. If you forgot, run `git commit --amend -s` for one commit or `git rebase --signoff main` for several.

## What not to commit

- Model weights or other large binaries. Models are downloaded at first run.
- Secrets, signing certificates or provisioning profiles.
- Code or models under non-commercial or copyleft licences (for example CC BY-NC or AGPL). Check `NOTICE` and ask in an issue if unsure.

## Reviews

A maintainer will usually respond within a few days. Reviews are about the code, never the person. If a review comment is unclear, ask. That's what reviews are for.
