# Changelog

Format: [Keep a Changelog](https://keepachangelog.com), versions follow [SemVer](https://semver.org).

## [1.32.0]

- Design System: add `Space.xxl`, `Layout` (`readingWidth`, `workbenchWidth`, `railCollapsed`, `railExpanded`), `Typography` scale, and separate `Theme.interactive` from `Theme.positive` in `Design.swift`, plus `⌘1..⌘5` tab tooltips.
- UI/UX & Hierarchy: stack `toast` and `pendingSend` in `RootView` to prevent overlap, calm `HomeView` metric colors, compact `DiffView` file-list controls at narrow widths with safe `NSCursor.push()`/`pop()`, and unify `Add comment` + single primary CTA in `ReviewView`.
- Review & Settings: collapse `dropped` comment cards to a single-line row with `Restore`, differentiate batch/chat icons from `sparkles`, refine `SettingsView` collapsed rail to `56pt`, and tuck `RulesPane` rename/delete actions into a section menu.

## [1.30.4]

- Light Mode: introduce a tailored high-contrast Light Mode palette (neutral `#F6F7F9` canvas, crisp `#FFFFFF` surfaces, deeper emerald/amber/crimson semantic tones) and soft tinted sidebar selection.
- Fix: fix Light Mode hover/summary backgrounds in `HoverCopy` and `PrTimelineView`, use safe `.set()` cursor handling on the `DiffView` divider, and ensure `loadingDetail` resets cleanly when switching PRs.

## [1.30.3]

- Fix: reset `loadingDetail` on PR switches and guard `loadSelected()` with a sequence token so switching quickly to a cached PR never leaves `Approve`, `Re-run review`, or `Submit` stuck disabled.

## [1.30.2]

- UI/UX & Light Mode: fix CommentAssist proposal box contrast in Light Mode, add crisp hairline borders to HomeView stat tiles and Walkthrough uncovered files, and frame the Walkthrough empty state icon.
- Motion & Hover: add smooth step transitions and rail hover in Walkthrough, hover highlights on Diff comment index rows, animated CommentAssist feedback cards, numeric transitions on HomeView stats, and animated warning cards in Submit.

## [1.30.1]

- Motion & Polish: add rolling numeric transitions for counters and timers, smooth opacity transitions between detail tabs and settings panes, animated Quick Open selection, sliding sidebar queue banner, and checkmark bounce feedback on comment accept (all respecting Reduce Motion).

## [1.30.0]

- UI/UX: reduce badge noise in the sidebar and PR header, move the dry-run indicator to the submit bar, and add crisp card borders and consistent corner radii.
- Review & Threads: refine CommentCard and ThreadCard action hierarchy, add hover feedback on rows and diff links, and make thread file:line links jump to the diff.
- Diff: add a draggable file-list divider (width persisted) and a keyboard/drag hint footer.
- Settings: group settings panes into logical sections and add an Appearance picker (Dark, Light, System).
- Navigation & Help: add Quick Open (`⌘K`) to the main toolbar with diff-size previews and keyboard hints, keycap pills in Shortcuts (`?`), and a structured Welcome sheet.

## [1.28.2]

- Review: make the suggested review message actionable with a visible Review & submit button that opens the prefilled confirmation form.

## [1.29.0]

- Ask AI: format answers with readable Markdown, keep code and prose selectable, copy complete responses, and prevent duplicate sends while a response is running.
- Walkthrough: preserve selection across prose and cited code, with more space between source references and code snippets.

## [1.28.1]

- Review: ignore merge-order dependencies in review verdicts, focus CI messages on checks for the target PR, and don't ask authors to arrange another review.

## [1.28.0]

- Review: keep dropped AI findings suppressed across reruns and verify previously resolved threads against the current code.
- Review: distinguish code findings from failed checks and external blockers; generate an actionable, editable review message for Comment recommendations.
- Submit review: preview the suggested message, prefill it with the recommended verdict, and clear it after a successful submission.

## [1.27.1]

- Diff: remove the blue hunk header after expanding its hidden context, while keeping other gaps independently expandable.

## [1.27.0]

- Walkthrough: ask follow-up questions about each step and keep conversations across restarts. Regenerating a walkthrough clears its conversations.
- Review: show the original comment in Ask AI and render basic Markdown in comments and conversations.
- Submit review: inspect complete earlier threads and replies before selecting them for resolution; selection collapses the thread, which can be reopened independently.
- Sidebar: show ticket groups before repository groups, keep disclosure arrows visible and match keyboard navigation to the displayed order.
- Review: keep the AI's recommendation unchanged and avoid implying that no new comments means no blockers.
- Submit review: use the normal confirmation action instead of a destructive one.

## [1.26.3]

- Diagnostics: add structured, correlated app/backend logs, redact common credentials, capture GitHub review validation details, and log updater installation steps.

## [1.26.2]

- Ask AI: show the submitted question immediately while the response is being generated, and restore it to the input if the request fails.

## [1.26.1]

- Review: inline comments can be added to the current diff after the PR got new commits, without re-running the review. Each comment remembers its commit; outdated accepted inline comments must be dropped before submitting.

## [1.26.0]

- Review: add PR-wide comments with AI check and rewrite support; submit them as the review body while keeping inline comments available.

## [1.25.1]

- Sidebar: retry avatar loading after transient failures and avoid caching failed requests.

## [1.25.0]

- Sidebar: group PRs with the same ticket key, with configurable global and per-repository title regexes. Reviews from a ticket group now include the other PR diffs as shared context.

## [1.24.3]

- Diff: clicking a comment in the file panel opens the folded context containing its line and jumps to it.

## [1.24.2]

- Menu bar: the icon is a little smaller, to match the other menu bar icons.

## [1.24.1]

- Menu bar: the icon is a little smaller, and the menu now shows a "Needs your attention" header, when the list was last updated, "See all involved" when nothing is waiting on you, Settings… (⌘,) and shortcuts for Refresh (⌘R) and Quit (⌘Q).

## [1.24.0]

- Background mode: a new Settings → Pull requests → Background option keeps Multiverse running in the menu bar after you close the window. Quit (⌘Q, Dock) then only closes the window and the Dock icon goes away; use Quit Multiverse in the menu bar item to exit. Turn it off and closing the window or choosing Quit exits the app and hides the menu bar item.
- Start at login in the background: optional, starts Multiverse silently in the menu bar. macOS may ask you to approve it in Login Items.
- New menu bar icon (the infinity mark), sized and tinted like the other menu bar icons, with the number of PRs needing attention.
- Home: the empty screen now says "Nothing needs your review" when other PRs are still open, counts "Involved PRs", adapts the stat tiles to the window width and shows when the list was last updated.

## [1.23.0]

- Diff: the 💬 badge on a file in the file panel expands the list of its comments, including proposed ones. Click one to jump to its line.
- Diff: jumping to a line is reliable now, also when another line is still highlighted, and the highlight stays on the right line.

## [1.22.0]

- Diff: a Comments button folds or shows all review threads, or only the resolved ones, and each thread has its own fold chevron.
- Diff: comments on a whole file now show above the diff, including for files that were only renamed.
- Diff: Find in file jumps to the next or previous match reliably and marks it.

## [1.21.0]

- Timeline: click a commit to see only that commit's diff. For a group of commits, expand it to pick one, several or all of them.
- Review: clicking a comment's file:line link now waits for the diff to be ready, scrolls to the line and highlights it.

## [1.20.3]

- Diff: threads have Resolve and Reopen buttons, so you can close a thread without replying.
- Review: a notice appears when the PR has new commits since the AI review, with a Re-run review button.
- Review: the Add comment button and the filter bar now line up with the rest of the content.
- Updates: the check now writes to the log, and a clear message explains when the GitHub CLI is not signed in to github.com or cannot see the repository.

## [1.20.2]

- Diff: a comment the app posted no longer shows twice (once as a draft and once as the GitHub thread).
- Diff: threads have a Reply button that opens the full thread, where you can reply, resolve, and use Suggest, Rewrite and Check with AI.

## [1.20.1]

- Diff: comments on code that is no longer in the diff (outdated threads) now show at the end of the file, not at the top.
- Submit review: an approval or comment with no accepted comments can be sent even if the PR has new commits (it applies to the latest commit, with a notice). With accepted comments it still asks you to re-run the review first. The duplicate warning is gone.
- Every dialog now closes with the red dot at its top left, like the Settings window.
- The Refresh button moved from the title bar to the sidebar header, next to Review and the filter, with icons of the same size.

## [1.20.0]

- Diff: each hidden block of unchanged lines has its own "expand" control, so you no longer have to expand everything.
- Settings: a compact icon rail replaces the sidebar, with a collapse toggle in the title bar like the main window.
- Walkthrough: "Looks good" moves on to the next step, and a ⋯ menu replaces "Generate again" with "Clear decisions" and "Regenerate walkthrough" (both ask first).
- Editing a comment now has a "Blocker" toggle.
- Submit review: the dialog closes when you send, the toast keeps the undo countdown and then shows the result. Errors stay until dismissed.

## [1.19.1]

- Sidebar: the status dot on avatars now only shows when a PR needs attention (green, red or amber) and a tooltip explains why.

## [1.19.0]

- Updates: once a new version is downloaded, a banner says it is ready with "Restart now" and "Later", a system notification appears once per version, and the sidebar button now reads "Restart to install X".

## [1.18.0]

- Speed: PRs you already opened show instantly when you come back to them, and the Timeline too. Everything is still refetched from GitHub in the background and replaced, so the cache never decides what is current.
- While a PR refreshes, Submit and the header actions are disabled so nothing is sent from stale data.
- Hovering a PR in the sidebar prefetches it.
- The PR list is saved on disk and shown at once when the app starts, until the real list arrives.
- Diff: the code search filter runs off the main thread, and parsed diffs are cached.
- Fix: split view memo could keep a stale layout after a refresh.

## [1.17.1]

- Timeline: "on an older version" now only shows when newer commits already existed at the moment the review was submitted.
- Header: clicking the branch name copies it, like the commit hash, with a brief check mark.
- Timeline: rows are now a single horizontal line (title, detail, inline comments, time), and the stats are one compact strip.
- Timeline: "Hide bots" now also catches GitHub Apps (flagged by GitHub as Bot) and common bot accounts such as github-actions.
- Click-to-copy branch and hash show a pointer cursor and a hover highlight.
- Spacing polish on the PR header and the timeline: breathing room above the tabs, tabs aligned with the title, clearer day groups, and the rail no longer touches the icons.

## [1.17.0]

- Timeline: a review written on an earlier commit now says "on an older version" in amber, with a tooltip telling how many commits were pushed after it, so a late "changes requested" is no longer a mystery.
- Tests: 109 backend and 77 Swift.

## [1.16.0]

- Diff: rewritten as a native AppKit view that draws only the lines on screen, so scrolling is as smooth as in a browser or IDE, even on very large files. Threads, drafts, Find, side by side, the minimap and drag-to-comment behave as before.
- Fix: switching to side by side keeps you on the same line instead of leaving a blank pane.
- Tests: 108 backend and 77 Swift, including new tests for the diff rules and layout.
- Known gap: screen readers see the diff as a single element, not line by line.

## [1.15.6]

- Diff: files up to 2500 rows are laid out at once instead of lazily, so scrolling no longer jumps when the app guesses the height of rows it has not drawn yet.

## [1.15.5]

- Walkthrough: a claim is no longer accepted on a very short quote (a brace, an import), and the log says why each claim or file was dropped.
- Fix: a review that fails or times out no longer leaves its AI session running. A settings import over 2 MB is refused.
- Fix: clicking Accept or Reject on walkthrough steps quickly can no longer have an older answer undo the latest click.
- Tests: 108 backend and 46 Swift.

## [1.15.4]

- Fix: a slow PR load no longer clears the loading state of the PR you switched to, and a double click on Send cannot post twice.
- Diff: syntax highlighting is prepared in the background after the diff opens, so the first scroll is smoother.

## [1.15.3]

- Updates: a download without a checksum is now refused, and installing swaps the app through a sibling copy with rollback, so a failed copy no longer leaves you without the app.

## [1.15.2]

- Fix: editing, accepting or deleting comments no longer loses changes when two things touch the same draft at once (including a slow AI answer to a question). Drafts are saved atomically with a lock.
- Fix: submitting a review posts it first and resolves threads afterwards, so a failed resolution can no longer leave the review unposted or posted twice. A double click no longer posts twice.
- Fix: diffs with Windows line endings (CRLF) were merged into one line and file names broke.
- Fix: an oversized request is now a 413 and malformed JSON a 400, instead of a 500. Invalid comment status or severity is rejected.
- Walkthrough: the log now says why each claim was dropped.
- Tests: 106 backend and 46 Swift.

## [1.15.1]

- Diff: Find in file now moves to the next match with Return (previous with Shift+Return), with ▲▼ buttons and ⌘G / ⇧⌘G. Before, only the first match was reachable.

## [1.15.0]

- PR header shows the branch (head → base) and the short commit hash being reviewed; click the hash to copy the full one.

## [1.14.1]

- Diff: smoother scrolling. The minimap position and row frames no longer re-render the whole diff on every scroll frame.

## [1.14.0]

- Timeline: a force-push now says what changed (old sha → new sha and the new headline) and reviews show the commit they were made on, so you can see why a PR came back to you.
- Timeline: rebased or amended commits keep their old dates; they are now placed after the event that preceded them instead of before your review.

## [1.13.1]

- Logo in the README.

## [1.13.0]

- Account popover has a "Log out" button (signs the Copilot account out).
- When the open PR leaves "Needs attention" (for example after you approve it), the app goes to "All caught up" instead of keeping it open.

## [1.12.2]

- README and the welcome sheet brought up to date: new tabs, Walkthrough, Timeline filters, Check and Rewrite with AI, the writing model and the Submit bar.

## [1.12.1]

- Timeline: "Since my last review" is off by default; turn it on when you want it.

## [1.12.0]

- Timeline filters: "Since my last review" (on by default when you already reviewed the PR), Commits, Reviews and Comments toggles, and "Hide bots" when bots are present. State changes like merged, closed and force-push are always shown.

## [1.11.0]

- Settings → AI model has a new "Writing tools model" for Rewrite with AI, Check with AI and suggested thread replies, so they can run on a faster, cheaper model than the review. Default is "Same as review"; profiles can override it. The model lists now show a price tier ($ to $$$$) next to each model.
- "Submit review" is now one bar at the bottom of every tab, next to the accepted-comments counter, instead of a button in the header. The "Skip AI and submit" button is gone because the bar is always there.

## [1.10.0]

- Walkthrough: a "Clear" link next to the progress count wipes your decisions on that walkthrough (with a confirmation). Comments you already added to Review stay.

## [1.9.2]

- On the Review tab, "Submit review" sits next to the accepted-comments counter in the bottom bar. On the other tabs it stays in the PR header (with the count).

## [1.9.1]

- Review no longer has a second "Submit review" button in its bottom bar; the one in the PR header is the only one.

## [1.9.0]

- New "Check with AI" when you write a comment: it reads the code and says whether what you wrote is backed by it, partly right, or not supported, citing file and line. Available in the Diff comment form and in the Walkthrough doubt/problem form.
- "Rewrite with AI" is now in the Walkthrough form too, and in both places the rewrite is only a proposal: choose "Use this" or "Keep mine" (replaces the old "Undo rewrite").

## [1.8.0]

- Walkthrough: "I have a doubt" and "Problem" now open a small form to write the comment, anchored to the code the step cites (pick the line if there are several). It lands in Review as your comment: a doubt as optional, a problem as a blocker.
- The Submit screen opens on "Request changes" when you have accepted blockers.

## [1.7.0]

- Submit is no longer a tab. "Submit review" is a button in the PR header (with the number of accepted comments) and opens the verdict and posting screen as a sheet, from any tab.
- Tabs are now ordered by how you work: Review, Walkthrough, Diff, Ask AI, Timeline. Shortcuts are ⌘1–5.

## [1.6.2]

- The Walkthrough tab is no longer restored on launch or kept when you pick another PR; PRs open on Review.
- Walkthrough redesign: coloured risk pills and step markers, green / amber / red decision buttons, a prominent "Generate walkthrough" action, and darker code blocks with a border.
- The "All caught up" home screen shows a loading state until the PR lists have loaded.

## [1.6.1]

- Fix: the Walkthrough sometimes failed with "could not back its walkthrough". The AI now reads files with line numbers, citations whose lines are slightly off are moved to where the quoted code really is, and an empty answer is retried once.

## [1.6.0]

- New Walkthrough tab (between Timeline and Review): on demand, the AI explains the PR in the order the feature works. Every statement cites a file and lines, and Multiverse checks the lines and the quoted code against the real files, dropping what it cannot back. Files no step mentions are listed.
- Mark each step "Looks good", "I have a doubt" or "Problem"; decisions are saved per commit. "Open in Diff" jumps to the cited line.
- Tab shortcuts are now ⌘1–6.

## [1.5.1]

- Fix: after approving or requesting changes, the PR now shows "You approved" / "You requested changes" straight away instead of looking untouched.
- Fix: the message box in the Approve dialog loses focus (no blinking cursor) while the approval is being sent.

## [1.5.0]

- New Timeline tab, the first tab of every PR: when it was opened, commits, reviews, requests, ready/merge events and the current CI, grouped by day. Your own events are highlighted.
- Consecutive commits or reviews by the same person are folded into one line; empty reviews that GitHub creates when replying to a thread are hidden.
- Tab shortcuts are now 1–5 = Timeline, Review, Diff, Ask AI, Submit (Review moved from 1 to 2).
- The Approve button is hidden when you already approved the current version of the PR.

## [1.4.0]

- When no PR is waiting for you, the right panel now shows a summary (open PRs, approved by you, ready to merge, CI failing) and a "Waiting on others" list; clicking a row opens the PR.

## [1.3.1]

- Fix: section headings in the Review tab (Open threads, Skimmed, Resolved threads, the other-reviewers switch) lined up with the card edge instead of the text inside the cards.

## [1.3.0]

- Review tab and Diff: by default only threads you started are listed. A switch "Show threads from other reviewers (N)" adds the others, marked "Started by X" and slightly dimmed; they get no AI reply suggestions.
- Every comment from someone else is labelled "Author" (the PR author) or "Reviewer".

## [1.2.2]

- Fix: the review message, verdict and thread checkboxes are locked while a review is being submitted.

## [1.2.1]

- Fix: success messages (thread resolved, reply posted, review cancelled) no longer look like errors; they are green with a check icon, errors keep red with a warning icon.

## [1.2.0]

- Review tab: replies to your threads are drafted by the AI automatically, once per new reply. Each thread shows a "Suggested reply" with Send, Send & resolve and Edit; Reply and Resolve stay available.
- Auto-update: checks the GitHub releases every few hours, downloads the new version in the background and installs it when you click "Update to X" (sidebar footer or Settings > About & updates). It can be turned off there. Needs the `gh` CLI logged in to github.com.
- The installed version is shown in the sidebar footer and in Settings > About & updates.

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
