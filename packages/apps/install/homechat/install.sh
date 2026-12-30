#!/usr/bin/env bash
# install: homechat (category: apps)
# Runs on 'dots install apps' (or --only <name>) after the category's packages.
# MUST be idempotent — safe to run again on every install.
#
# Home Assistant chat overlay (Super+A). The code is stowed with quickshell —
# overview in stow/quickshell/.config/quickshell/modules/homechat/README.md.
# A dots app (docs/APPS.md in the quickshell config). Needs:
#   - jq
#   - pi (packages/agents/install/pi) + its extension pi-claude-bridge
#   - a "homeassistant" MCP server in pi's mcp.json. Its URL is a secret: asked
#     for here, stored only in that gitignored file. Empty answer = later.
#
# Re-run any time with:  dots install apps --only homechat
#
#   install.sh --check   exit 0 if everything is there, 1 if not (no output,
#                        no network) — HomeChatService.checkInstalled
set -euo pipefail

PACKAGES=(jq)
AGENT_DIR="$HOME/.config/pi/agent"
MCP="$AGENT_DIR/mcp.json"
PI="$HOME/.local/bin/pi"

has_packages() { pacman -Q "${PACKAGES[@]}" >/dev/null 2>&1; }
has_bridge()   { [ -d "$AGENT_DIR/npm/node_modules/pi-claude-bridge" ]; }
has_server()   { jq -e '.mcpServers.homeassistant | .url // .command' "$MCP" >/dev/null 2>&1; }

if [ "${1:-}" = --check ]; then
    has_packages && [ -x "$PI" ] && has_bridge && has_server
    exit
fi

has_packages || sudo pacman -S --needed --noconfirm "${PACKAGES[@]}"

[ -x "$PI" ] || bash "$(dirname "${BASH_SOURCE[0]}")/../../../agents/install/pi/install.sh"
[ -x "$PI" ] || { echo "homechat: $PI is missing after installing pi" >&2; exit 1; }

if ! has_bridge; then
    # node may only exist as pi's private copy
    PATH="$PATH:$HOME/.local/share/pi-node/current/bin" \
        PI_CODING_AGENT_DIR="$AGENT_DIR" "$PI" install npm:pi-claude-bridge
fi

if ! has_server; then
    url=""
    if [ -t 0 ]; then
        url="$(gum input --password --header "Home Assistant MCP URL (empty = later)" \
            --placeholder "http://<home-assistant>:9584/private_…")" || url=""
    fi
    case "$url" in
        http://*|https://*) ;;
        "") echo "homechat: no Home Assistant URL yet — run 'dots install apps --only homechat' again to add it"
            exit 0 ;;
        *)  echo "homechat: not a http(s) URL" >&2; exit 1 ;;
    esac
    [ -s "$MCP" ] || (umask 077; mkdir -p "$AGENT_DIR"; echo '{}' > "$MCP")
    # URL via the environment: argv is visible to other processes. Written
    # through the file (no mv): keeps its mode, and a broken file stops jq first
    new="$(HA_URL="$url" jq '.mcpServers.homeassistant = { url: env.HA_URL }' "$MCP")"
    printf '%s\n' "$new" > "$MCP"
fi

echo "homechat ready — Super+A (Claude login missing? run 'claude' once)"
