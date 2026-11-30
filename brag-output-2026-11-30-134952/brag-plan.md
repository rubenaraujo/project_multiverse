# Brag Plan: Multiverse

## What is this app?
Multiverse is a native macOS app for reviewing pending GitHub pull requests, with AI-drafted comments, a diff view, follow-up questions, and a user-controlled submit flow.

## The angle
Treat the review queue like a very serious operational problem, then show the actual product flow: select a pending PR, run an AI review, inspect the proposed comments, and choose what to submit. The joke is the quiet confidence of making code review feel orderly; the product's safeguard is the real punchline.

## Hook (first 2-3 seconds)
A dark, recognizable Multiverse review queue appears immediately, with the exact label “Live pending PRs.” The sample list is visibly fictional; no account or repository data is used.

## Key moments (the middle)
- Select a sample PR and start “Run review”; show the real “Reviewing…” state.
- Reveal the Review tab with “Suggested: Request changes” and the real “Blocker” / “Optional” labels.
- Accept the proposed comments, then move toward “Continue to Submit.”

## Outro / punchline
Land on “Multiverse” and “Nothing is posted without your say-so.” The product name and explicit-submit safeguard get a calm, confident hold.

## User flow worth showing
Pending PR list → run an AI review → inspect/accept suggested comments → continue to the user-controlled submit step.

## Tone
- Preset: deadpan
- Creative direction: restrained fake startup launch for an unusually careful code-review app
- Interpretation: composed, serious UI reveals; sparse copy; one small musical bed and a few quiet interaction sounds. The product supplies the humor, not exaggerated claims.

## Format: landscape — 1920x1080
## Duration: 20 seconds

## Visual identity (from the project)
- Background: `#1C1C1E` (approximation of the macOS dark window background; the source uses system semantic colors)
- Accent: `#32D74B` (approximation of the source's system green)
- Text: `#F5F5F7` (approximation of primary system text in dark appearance)
- Display font: system SF Pro in the app; use bundled Inter 700 as the closest portable equivalent
- Body font: system SF Pro in the app; use bundled Inter 400 as the closest portable equivalent
- Strongest visual element: the dark SwiftUI three-pane review workspace, especially the pending-PR sidebar and review-comment cards.

## Share copy (draft)
Multiverse brings pending GitHub PRs, AI-drafted comments, and the diff into one native Mac app. Nothing is posted without your say-so.

## Audio direction
- Role: sparse professional accents
- Music: `happy-beats-business-moves-vol-9-by-ende-dot-app.mp3`, low-key business groove played straight
- Music treatment: begin at 0s, low under the UI, fade in over 0.4s and fade out over the final 1.5s; keep below the product moments.
- Music cue guidance: bundled preset `assets/music/cues/happy-beats-business-moves-vol-9-by-ende-dot-app.music-cues.json`, estimated 114.84 BPM. Target the app reveal near 4.23s, the review-summary moment near 10.54s, and the selection/submit handoff near 12.65s. The two comment cards may land on the 7.92s and 8.96s beats; keep both readable and hold them together after the second reveal. Cues are optional; prioritize legibility.
- Audio-reactive treatment: subtle; let the green status accent or review panel presence respond gently to the music, with no waveform or pulsing text.
- SFX posture: sparse, quiet, and motion-matched; favor a restrained UI click and one soft reveal.
- Audio-coupled moments: PR selection/run-review click; sequential comment-card arrivals; accept/continue handoff; soft final brand landing.
- Restraint rule: no notification barrage, no fake typing, and no sound implying a real GitHub submission.

## Storyboard

### Scene 1 — Pending queue — 3s
The actual product idea is visible from frame one: a dark macOS-style review workspace, sidebar rows, and the exact heading “Live pending PRs.” Use only fictional `demo-service` / `sample-dev` records and mark the interface “ILLUSTRATIVE DATA.”
Sequential/interaction: yes — the sample PR rows settle into the sidebar, then one row is selected.
Audio intent: restrained bed starts; one soft selection click.
Audio-coupled idea: row selection lands on a nearby beat, without extra text.
Music: low, clean, deadpan.
Transition mood: hard, motivated cut on the selected row → Scene 2

### Scene 2 — Start review — 3.5s
The selected PR opens in the detail pane. A cursor selects the real “Run review” action; the control changes to “Reviewing…” and the Review tab becomes active. Supporting copy: “AI-drafted comments.”
Sequential/interaction: yes — select the PR, click “Run review,” then show the real reviewing state.
Audio intent: one quiet click; music stays understated.
Audio-coupled idea: click/review state change near 4.23s.
Music: same restrained bed.
Transition mood: clean UI cut → Scene 3

### Scene 3 — Review draft — 4.5s
Show the product's review-summary and comment-card pattern. Use “Suggested: Request changes,” “Blocker,” and “Optional” as the actual interface labels; any example comment content is explicitly fictional and never resembles a real review.
Sequential/interaction: yes — two illustrative comment cards arrive one at a time around 7.92s and 8.96s, then remain together on screen.
Audio intent: a soft reveal sound on the summary; no rapid-fire ticks.
Audio-coupled idea: card entrances follow the beat grid but hold long enough to scan.
Music: same bed; the summary lands near 10.54s.
Transition mood: minimal crossfade → Scene 4

### Scene 4 — Your call — 4s
Show one illustrative comment accepted, the real “Accept all” and “Continue to Submit” controls, and a clear visual choice before any send action. Text: “You choose what gets sent.”
Sequential/interaction: yes — click “Accept all,” then move the cursor to “Continue to Submit”; do not depict a real post.
Audio intent: a quiet click at the choice; let the UI communicate safety.
Audio-coupled idea: the accepted state lands near 12.65s; keep the supporting line settled and readable.
Music: same bed.
Transition mood: soft fade → Scene 5

### Scene 5 — Product / safeguard — 5s
End card holds “Multiverse” and the grounded product promise: “Nothing is posted without your say-so.” Use the logo mark if it remains legible; keep the same dark surface and green accent.
Sequential/interaction: none.
Audio intent: one restrained soft landing; music fades under the final line.
Audio-coupled idea: final title lands cleanly; no extra flourish.
Music: final fade over 1.5s.
Transition mood: hold to black → end

**Music mood for this video:** deadpan
**Audio summary:** A low-volume, clean business groove supports the review journey, with only a few quiet cues for genuine UI actions and a gentle final fade.
