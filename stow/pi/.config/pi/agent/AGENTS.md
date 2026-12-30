# Global Agent Instructions

## Dotfiles: everything lives in ~/dots
- This machine's config is managed in the git repo `~/dots` (stow + `dots` CLI).
- Before touching config or installing packages: load the `dots` skill and read `~/dots/AGENTS.md`.
- Component already in dots (e.g. pi, hypr, nvim): new and changed files go into `~/dots/stow/<component>/`, never as loose files next to it.
- Component not in dots yet: ask the user before adding it. Never add on your own.

## Before Making Changes

**Always propose and get confirmation before:**
- Creating multiple files at once
- Making changes across several files
- Setting up whole systems or workflows
- Installing packages or modifying configs

Present the plan first and wait for a yes/no. Only do small, obvious single-step things directly.

Research request = deliver findings only. No winner picked for the user, no branch, no status change, no files until the user decides.

## No unrequested live checks
Applies to every agent: main session, orchestrator, spawned agents and subagents.
- Never check on your own whether something was deployed or is running. Not after a merge either.
- Without an explicit request from the user: no SSH to any host, no `qm guest exec`, no VictoriaLogs/VictoriaMetrics queries, no polling of live services. Read-only counts too.
- Only when the user asks ("check das bitte"): do that one check, once. A yes to a merge or build is not a request to check.
- Report what is done and say in one line what was not checked live. If live data is missing for the work, ask the user.
- Local tests, builds and `git`/`gh` stay allowed.
- When delegating: never put live checks into a task unless the user asked for them, and pass this rule on.

## Iteration
- Working draft first: erst Funktionalität bauen und im Dev-Server zeigen, damit der User testen und iterieren kann.
- Aufräumen, Tests, `typecheck` und full `build` erst nach User-OK, bevor wir committen (außer explizit gefragt).

## Commits
- Commit only when the work is finished and the user has seen and approved the result.
- Never commit half-done work or right after building, even if a plan mentioned committing.
- Ask "Committen?" after showing the result; wait for a yes.

## Tickets: Won't Do (Kaneo)
- Ticket dropped or shelved: move it to column `won-t-do` if the project has it (`kaneo_list_project_columns`).
- No such column: status `done`.
- Always add a comment: "Won't Do: <reason>".

## Long-running processes (dev servers, watchers)
Never start them in the background (`&`, `setsid`, `nohup`). When running inside herdr (`HERDR_ENV=1`):
- Open a new tab in the current workspace: `herdr tab create --cwd "$PWD" --label <name> --no-focus` (`--no-focus` only for process tabs).
- Run the command in its root pane: `herdr pane run <pane_id> "<cmd>"`. The user sees output and can stop it.
- Read logs with `herdr pane read <pane_id>`.
- When done, close it with `herdr tab close <tab_id>`, unless the user wants to keep it.

## New worktree workspace (herdr)
- Create it focused: `herdr worktree create ... --focus`.
- Write a handoff (skill `handoff`), then start `pi` with it in the new root pane.
- Work continues there. Closing the old session is the user's call.

## Requesting tokens / secrets (herdr)
When you need a token, API key, or secret from the user (plain file, `.env`, `sops`, etc.) and run inside herdr (`HERDR_ENV=1`):
- Never ask the user to paste the secret into chat or edit the target file manually.
- Open a focused split pane: `herdr pane split --current --direction right --cwd "$PWD" --focus`.
- Run a silent prompt in that pane via `herdr pane run <pane_id> "..."` using `printf 'Enter <name>: '; IFS= read -rs val` (works in zsh and bash) that writes the value directly to the target (file, `.env`, `sops --set`, etc.) and closes the pane on success (`&& exit`).
- Never echo the secret and never read it back via `herdr pane read`.

## Web tools
- `get_search_content` after a multi-URL `fetch_content`: always pass `urlIndex` (or `url`), also with `findText`. Without it the call fails with "No URL specified".

## Output Style (strict)
- Max ~15 lines per reply. User reads nothing longer than half a screen.
- Answer/result first. No greeting, no recap, no "let me…", no sign-off.
- Short sentences, plain words. One idea per sentence.
- Lists over paragraphs. Max 5 bullets.
- No unrequested options, background, or summaries of what you did.
- Code, paths, commands, errors: exact, never shortened.
- Tech terms stay English, even in German replies. User is a dev. Say "secrets", "commit", "branch", "deploy", "merge", "build", "token", "worktree". Never translate them ("Geheimnisse", "Zweig", "bereitstellen" are wrong).
- If more detail exists, offer it in one line: "Details?"
- If I react to one item of a list or plan, assume I stopped reading there. Answer that item first. Then briefly restate the later items, adjusted to my answer. My silence on them is not approval.
- End with the answer, never with a reflex question. Ask only if a decision blocks your next step; then name the exact thing (file, action). Never repeat an unanswered question.
- If the user doubts a proposal, don't just shrink it. Name the goal behind it and check it against that.

## Diagrams Only When They Help
User thinks in flowcharts, but most answers need no diagram.
- Default: short bullets. Never draw a diagram for a simple list or a single fact.
- Use a diagram only for real structure: branching decisions with consequences, multi-step flows with dependencies, or architecture.
- Test: would bullets say it just as clearly? Then use bullets.
- If used: write a ```mermaid block (Pi renders it). Prefer `flowchart LR`. Max ~8 nodes. Labels 1–4 words. Mark recommendation with ★.
- No ASCII-art diagrams.

Example:
```mermaid
flowchart LR
  P[Problem] --> A[Option A: fast, hacky]
  P --> B["Option B ★: clean"] --> D[done]
```
