#!/usr/bin/env bash
# Space search (prefix+f, see config.toml): fuzzy-find a herdr space by name or path.
#   Enter   jump to the space
#   Ctrl+O  jump there and start pi in a new tab
#   --list  only print the rows (id, dir, visible text; tab-separated)
set -euo pipefail

# Popups inherit the herdr server's PATH: started by Hyprland, that one lacks
# ~/.local/bin, where herdr itself lives.
PATH="$HOME/.local/bin:$PATH"

rows() {
    local panes
    panes="$(herdr pane list)"
    # dir: worktree checkout, else a pane of the active tab, else any pane
    herdr workspace list | jq -r --argjson panes "$panes" --arg home "$HOME" '
        def pad($n): . + (" " * ([$n - length, 0] | max));
        .result.workspaces
        | (map(.label | length) | max) as $w
        | .[] | . as $s
        | [$panes.result.panes[] | select(.workspace_id == $s.workspace_id)] as $p
        | ([$s.worktree.checkout_path,
            ($p[] | select(.tab_id == $s.active_tab_id) | .cwd),
            ($p[] | .cwd)]
           | map(select(. != null and (endswith(" (deleted)") | not)))
           | first // $home) as $dir
        | (if any($p[]; .agent) then $s.agent_status else "no agent" end) as $agent
        | [$s.workspace_id, $dir,
           ($s.label | pad($w)) + "  " + ($agent | pad(8)) + "  "
           + (if $dir == $home or ($dir | startswith($home + "/"))
              then "~" + $dir[($home | length):] else $dir end)]
        | join("\t")'
}

if [ "${1:-}" = --list ]; then rows; exit; fi

# Load first: fzf would paint over an error and show an empty list
if ! list="$(rows)"; then
    read -rsn1 -p "could not load the spaces - press any key"
    exit 1
fi

# Esc / no match: fzf exits non-zero → just close the popup
out="$(fzf <<<"$list" --delimiter=$'\t' --with-nth=3 --layout=reverse --color=16 \
    --prompt='space > ' --expect=ctrl-o \
    --header='enter: jump · ctrl-o: jump + new pi')" || exit 0

key="$(sed -n 1p <<<"$out")"
IFS=$'\t' read -r id dir _ <<<"$(sed -n 2p <<<"$out")"
[ -n "$id" ] || exit 0

herdr workspace focus "$id" >/dev/null
if [ "$key" = ctrl-o ]; then
    [ -d "$dir" ] || dir="$HOME"
    pane="$(herdr tab create --workspace "$id" --cwd "$dir" --focus | jq -r '.result.root_pane.pane_id')"
    herdr pane run "$pane" pi >/dev/null
fi
