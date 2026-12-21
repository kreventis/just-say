# Security Policy

Just Say can click, type and open apps on the user's Mac, so we treat safety bugs as security bugs.

## Reporting a vulnerability

**Please don't open a public issue.** Use GitHub's private vulnerability reporting instead: open the repository's **Security** tab and choose **Report a vulnerability**.

Please include:

- What you did, what Just Say did, and what you expected.
- The macOS version and the app involved.
- Whether on-screen content (a web page, an email or a document) influenced what Just Say did.

We aim to acknowledge reports within 3 working days and will keep you updated until the issue is fixed. We're happy to credit you in the release notes.

## In scope

- Any way to make Just Say act **without** a command from the user, or perform a consequential action (send, delete, pay, submit) **without** confirmation.
- Bypassing protected apps or the password-field refusal.
- Text on screen (prompt injection) changing what Just Say does.
- Anything that sends screen content, audio or keystrokes off the Mac.
- Permission or code-signing weaknesses in released builds.

## Supported versions

Only the latest release receives security fixes during the 0.x series.
