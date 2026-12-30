#!/usr/bin/env bash
# Pi, cut down to Home Assistant. The ONE place with the flags — used by the
# overlay (`--mode rpc`) and by "open in terminal" (`--session <file>`).
#
# Nothing is discovered: no extensions, skills, prompt templates, AGENTS.md.
# Loaded by hand: MCP support, the model provider, guard.ts. The tool allowlist
# leaves only Home Assistant's tools (no bash/read/edit/write).
# .pi/mcp.json is generated on every start (gitignored): Home Assistant's tools
# direct, every other server of the user's mcp.json off. No URLs in it.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
agent_dir=$HOME/.config/pi/agent
sessions=$HOME/.local/share/quickshell/homechat
mkdir -p "$sessions"
# node is only on the interactive shell's PATH
export PATH="$HOME/.local/share/pi-node/current/bin:$HOME/.local/bin:$PATH"
cd "$here"

mkdir -p .pi
jq '{ mcpServers: ((.mcpServers // {}) | with_entries(
        .value = if .key == "homeassistant" then { exposure: "direct" } else { enabled: false } end)) }' \
    "$agent_dir/mcp.json" > ".pi/mcp.json.$$"
mv ".pi/mcp.json.$$" .pi/mcp.json

exec "$HOME/.local/bin/pi" \
    --agent-dir "$agent_dir" \
    --session-dir "$sessions" \
    --no-extensions --no-skills --no-prompt-templates --no-context-files \
    -e builtin:mcp \
    -e "$agent_dir/npm/node_modules/pi-claude-bridge" \
    -e "$here/guard.ts" \
    --approve \
    --tools 'mcp__homeassistant__*' \
    --exclude-tools 'mcp__homeassistant__ha_report_issue' \
    --system-prompt "$here/system.md" \
    --thinking low \
    "$@"
