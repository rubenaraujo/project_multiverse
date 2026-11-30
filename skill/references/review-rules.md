# Review Rules

The rules `SKILL.md` applies when reviewing a PR. Managed from the app's Settings: a bullet starting with `[ ]` is switched off and ignored in reviews. To add a rule by hand, append a bullet under the matching section (or create a new `###` section under Priority Areas).

## Priority Areas

### Security & Safety
- Command injection risks (shell commands, subprocess with user input)
- Path traversal vulnerabilities
- Credential exposure or hardcoded secrets
- Missing input validation on external/untrusted data
- Error handling that could leak sensitive info
- SQL/NoSQL injection vulnerabilities
- Insecure deserialization (pickle, eval, exec, unsafe YAML load, etc.)
- Missing authentication/authorization checks
- Logs that contain personal data or secrets
- Overly broad permissions (IAM roles, token scopes, CORS)

### Correctness Issues
- Logic errors that could cause exceptions or incorrect behavior
- Race conditions in async/concurrent code
- Resource leaks (files, connections, cursors, sockets)
- Off-by-one errors or boundary conditions
- Missing error handling or overly broad catch-all clauses
- Mutable default arguments / shared mutable state
- Nullable/optional types that don't need to be nullable
- Error messages that don't add useful context

### Scope & Intent
- Changes outside the scope of the ticket/PR description (scope creep, unrelated refactors mixed in)
- Acceptance criteria of the ticket with no coverage in the diff

### Compatibility & Data
- Breaking changes to APIs, contracts, schemas, or events without versioning or a migration path
- Irreversible migrations, or migrations without a rollout/rollback plan
- New config or environment variables without documentation or a safe default
- New dependencies: is it needed, license, pinned version, maintenance status

### Robustness & Performance
- External calls without timeout, retry policy, or idempotency where retries can happen
- N+1 queries and loops that perform I/O per item
- Swallowed errors with no log or metric

### Observability & Documentation
- New critical paths without logging/metrics/alerting where the codebase has an established convention
- README, changelog, or API docs not updated when behavior changes
- New TODO/FIXME without an associated ticket

### Tests
- New behavior, new branches, and bug fixes without a test that would fail without the change
- Error paths and boundary conditions the change introduces but no test covers
- Tests that cannot fail (assert nothing, mock the code under test, or swallow exceptions)
- Changed behavior where the existing tests were edited to pass instead of updated deliberately

### Type Safety & Static Analysis
- Missing type annotations on public functions/exports
- Incorrect or overly loose type hints (`any`, wrong generic variance, etc.) without justification
- Type narrowing issues that could cause runtime errors

### Architecture, Patterns & Maintainability
- Code that violates existing patterns already established in the codebase
- Layering violations (e.g., lower layer importing from a higher layer, business logic leaking into endpoints/controllers instead of services)
- Missing validation/authorization at the entry-point layer
- Using a raw/untyped client where the codebase has a typed wrapper convention (e.g., direct cloud SDK client instead of an internal wrapper)
- Inefficient data access patterns where the codebase has an established efficient one (e.g., full table scan where an indexed query exists)
- Predictable future problems (needed migrations, scalability, maintenance burden)
- Overly defensive code with unnecessary checks
- Unneeded complexity in conditionals
- Comments that just restate the code (flag for removal)
- If a quick, low-risk fix is obvious near code you're already reviewing, suggest it

## Skip These (Low Value)

Do not comment on anything already enforced by the target repo's own CI/pre-commit tooling. Check first, but typically this includes:
- Style/formatting (formatter-owned, e.g., prettier/black/gofmt)
- Linting warnings (eslint/flake8/etc.)
- Type-checking errors (tsc/mypy/etc. will fail the build anyway)
- Test failures (CI will surface these)
- Import order (tooling-owned)
- Minor naming suggestions - unless truly confusing
- Suggestions to add comments to otherwise self-documenting code
- Pure refactoring suggestions - unless there's a clear bug or maintainability issue
- Logging suggestions - unless about errors or security events
- Pedantic accuracy nitpicks in text - unless they'd cause actual confusion or errors
- Points another reviewer or bot already made
