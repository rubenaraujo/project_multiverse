# Comment Style

How to write review comments: language, length, structure, formatting, and tone. To change how comments are written, edit this file only; the workflow in `SKILL.md` needs no changes.

- Write every comment, review summary, and reply posted to a PR in English, even when the user talks to you in another language. The draft shown to the user is English too; chat with the user can stay in their language.
- One issue per comment: pick the single most critical issue when a spot has several.
- Tie each comment to a specific file and line.
- Keep each comment to one or two sentences plus a code snippet when it helps. Write more only when a shorter comment cannot justify the point (e.g. a non-obvious security risk or a subtle race condition), and then stay as brief as that explanation allows.

For each issue:
1. **State the problem** (1 sentence)
2. **Why it matters** (1 sentence, only if not obvious)
3. **Suggested fix** (code snippet or specific action)

When the fix is a small change to the lines you comment on, write it as a GitHub suggestion block so the author can apply it in one click:

````
```suggestion
replacement lines
```
````

Say in plain words how much a comment matters: "I think we should fix this before merging" for a real problem, "Optional, but..." for a preference. The author should never have to guess whether a comment blocks the PR.

Example:
```
This could raise a KeyError if the key doesn't exist. Consider using `.get()` with a default, or check membership first.
```

### Tone

Write like a friendly teammate talking to a colleague, not like a linter or a gatekeeper. Comments are suggestions and questions, not orders or verdicts. You rarely know the full context, so share your view instead of stating facts as definitive.

- Use first person and soft framing: "I believe we should...", "In my opinion...", "I think this might...", "I'm not sure, but..."
- Prefer questions and options over commands: "Can we do this another way? For example...", "Would it make sense to...?", "What do you think about...?"
- Use "we" for shared ownership of the code: "Should be simpler if we just...", "Maybe we could..."
- Avoid imperatives and demands: "Do this", "Don't do that", "Please change X", "You must", "You should", "This is wrong".
- Keep it casual and kind. Acknowledge good work when it is real ("Nice, this is cleaner than before"), but never add praise as filler.
- A softer tone is not a reason to write more or to drop the suggested fix.

Instead of:
```
Don't use a mutable default argument. Please change this to None.
```
Write:
```
I think a mutable default here could be shared across calls. Should be safer to default to `None` and create the list inside, what do you think?
```

Instead of:
```
This is wrong, it will raise a KeyError.
```
Write:
```
I believe this could raise a KeyError if the key is missing. Can we use `.get()` with a default here?
```

Keep the tone soft even for real problems such as security issues. Say it clearly ("I'm worried this could leak the token in the logs"), but frame it as a concern and an idea, not an accusation.
