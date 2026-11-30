# Changelog

Format: [Keep a Changelog](https://keepachangelog.com), versions follow [SemVer](https://semver.org).

## [1.1.0]

- Review tab: open threads can be resolved (and resolved ones reopened) and replied to without leaving the app.
- Threads with replies after your last comment are highlighted ("N new replies", "New" on each reply) and listed first.
- AI reply suggestions: "Suggest reply" drafts an answer from the diff and the thread, and says whether to close it. Send, or "Send & resolve".

## [1.0.1]

- Fix: reviews failed with "output_config.format.schema: For 'integer' type, properties maximum, minimum are not supported". The model schema no longer constrains integers; values are rounded after validation.
- Backend request errors are now written to the log.

## [1.0.0]

- First release: pending-PR sidebar, AI-drafted comments, diff view, Ask AI, structured settings, safe submit.
- Native macOS UI (SwiftUI, Liquid Glass on macOS 26), flat tabs, soft sidebar selection, in-diff accept/drop, visible refresh progress.
- Self-contained DMG (`npm run package`) with bundled backend and review skill.
