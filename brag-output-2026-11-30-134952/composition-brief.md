# HyperFrames Composition Brief: Multiverse

## Objective
Create a restrained, startup-style brag video for Multiverse, a native macOS app for reviewing GitHub pull requests.

## Output
- Composition directory: `brag-output-2026-11-30-134952/composition/`
- Rendered video: `brag-output-2026-11-30-134952/brag.mp4`
- Format: landscape — 1920x1080
- Duration: 20 seconds

## Source Material
- Project root: `/Users/CTW00993/Projects/project_multiverse`
- Primary files read: `README.md`, `package.json`, `mac/Sources/Multiverse/Design.swift`, `SidebarView.swift`, `DetailHeader.swift`, `PRDetailView.swift`, `ReviewView.swift`, `Models.swift`
- Product name: Multiverse
- Tagline / strongest claim: “Nothing is posted without an explicit user action in the UI.” (README)
- Key UI or visual moment to recreate: dark SwiftUI review workspace; pending-PR sidebar; “Run review” / “Reviewing…” action; Review summary and comment cards; explicit accept/continue-to-submit choice.
- Copy that must appear verbatim:
  - “Live pending PRs”
  - “Run review”
  - “Reviewing…”
  - “AI-drafted comments”
  - “Suggested: Request changes”
  - “Blocker”
  - “Optional”
  - “Accept all”
  - “Continue to Submit”
  - “Nothing is posted without your say-so.”

## Creative Direction
- Tone preset: deadpan
- Creative direction: restrained fake startup launch for an unusually careful code-review app
- Interpretation: play the operational UI straight; use sparse copy, steady holds, restrained motion, and quiet sound.
- Angle: Follow a fictional pending PR through the real review workflow, ending on the explicit user-controlled submit safeguard.
- Hook: The actual review queue and “Live pending PRs” appear immediately.
- Outro / punchline: “Multiverse” / “Nothing is posted without your say-so.”
- Avoid:
  - Generic SaaS language or invented product metrics
  - Abstract filler visuals
  - Unrelated visual redesign
  - Any real account, repository, PR, author, comment, or personal data
  - Depicting a real GitHub submission

## Visual Identity
- Background: `#1C1C1E` (visual approximation of macOS dark window background)
- Text: `#F5F5F7` (visual approximation of primary text)
- Accent: `#32D74B` (visual approximation of system green)
- Display font: SF Pro in the source app; use bundled Inter 700 as a portable approximation
- Body font: SF Pro in the source app; use bundled Inter 400 as a portable approximation
- Visual references from the project: dark three-pane workspace, subdued system surfaces, green accepted/healthy status, red blocker status, flat underlined detail tabs.

## Storyboard
Use `brag-plan.md` as the creative contract.

Scene summary:
1. Pending queue — 3s — show “Live pending PRs” and clearly fictional sample rows.
2. Start review — 3.5s — select a PR and show “Run review” changing to “Reviewing…”.
3. Review draft — 4.5s — reveal “Suggested: Request changes” and two illustrative comment cards.
4. Your call — 4s — show “Accept all”, “Continue to Submit”, and “You choose what gets sent.”
5. Product / safeguard — 5s — finish on “Multiverse” and “Nothing is posted without your say-so.”

## Audio
- Audio role: sparse professional accents
- Audio arc: understated bed; quiet interaction/reveal cues; soft final fade
- Music: `happy-beats-business-moves-vol-9-by-ende-dot-app.mp3` (bundled CC BY 4.0)
- Music treatment: start at 0s, fade in over 0.4s, keep low under the UI, fade out over the final 1.5s
- Music cue guidance: use `assets/music/cues/happy-beats-business-moves-vol-9-by-ende-dot-app.music-cues.json`; estimated 114.84 BPM. Suggested moments: 4.23s (app reveal), 10.54s (review summary), 12.65s (accepted/submit handoff). Sequential card reveals can use 7.92s and 8.96s with readable holds. Cues are guidance, not a rigid edit.
- Audio-reactive treatment: subtle response on the green status accent or review-panel presence; no waveform or text pulsing.
- Audio-coupled moments:
  - PR selection and “Run review” — quiet UI click
  - Comment-card sequence — soft, restrained reveal
  - Accept/continue handoff — quiet click, no send sound
  - Final brand landing — soft accent with music fading under it
- SFX selection guidance: sparse, motion-matched, low high-frequency risk; see `/Users/CTW00993/.agents/skills/brag/assets/sfx/sfx-analysis.md`.
- Exact SFX choice: choose filenames, timestamps, and volumes based on the implemented motion; do not imply a real submission.
- Audio files: copy the selected track and SFX into `composition/assets/`; use project-relative paths only.

## HyperFrames Instructions
Follow the installed HyperFrames composition, registry, media-use, and CLI guidance. Keep the composition seek-safe and editable; keep all assets local. Use the storyboard and source interface patterns, not a generic product template. Do not write voiceover or captions. Run `npx hyperframes check` before preview. Preview locally and wait for approval before rendering.
