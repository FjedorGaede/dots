---
name: retro
description: Runs a retrospective on pi sessions — finds what annoyed the user (friction log, corrections, complaints) and proposes fixes to AGENTS.md or skills. Use only when the user asks for a retro, "retro machen", or invokes /skill:retro.
disable-model-invocation: true
---

# Retro

Goal: turn the user's frustration with agent behaviour into small, approved
changes to pi's steering files. Fix the environment, not the user.

## Files
- `log/friction.md` — written by `/friction`. Open items are `- [ ]`. Each has a session file + entry id.
- `log/pi-todo.md` — written by `/pi-todo`. Feature ideas for pi. Only report the open count unless the user asks.
- Sessions: `~/.config/pi/agent/sessions/<encoded-cwd>/*.jsonl` (one JSON entry per line, user turns are `"role":"user"`).

## Steps

1. **Delegate the digging.** Never read session JSONLs into your own context. Call the `subagent` tool with agent `scout` and this task (fill in scope):
   > Read `~/.config/pi/agent/skills/retro/log/friction.md` (open `- [ ]` items only). For each item, use `jq`/`grep` on its session file to pull the 2–3 turns before the entry id. Also scan <scope: current session = newest jsonl in the cwd's session dir | sessions the user named | last N days> for user messages that correct or complain (e.g. "nein", "nicht so", "falsch", "zu lang", "hab ich nicht gesagt", "warum", "stopp", swearing). Return at most 10 findings, grouped by recurring pattern, each: short user quote, what the agent did, how often it happened. No other output.
2. **Read the steering files** the findings touch: `~/.config/pi/agent/AGENTS.md` and any named skill.
3. **Propose at most 5 changes**, worst first. For each: pattern → concrete edit (exact line to add, sharpen, or **delete**). Prefer sharpening or deleting over adding; an existing rule that was ignored needs better wording, not a duplicate. If no rule could have prevented it, say so.
4. **Wait for the user's yes per item.** Apply only approved edits. Files are in `~/dots` — do not commit.
5. **Close the loop:** mark handled friction items `- [x]`. Report open `pi-todo` count in one line.

## Guard
If a conclusion is "the rule is fine, the user should phrase it differently", it is almost certainly wrong. Ask what the rule failed to do.
