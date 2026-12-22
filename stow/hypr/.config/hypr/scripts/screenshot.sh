#!/usr/bin/env bash
# Screenshot to clipboard; the notification's Edit button (or a click on it)
# opens the image in satty. Enter in satty copies the edited image and closes.
#
#   screenshot.sh region|window|output
#
# Esc during the selection does nothing (no clipboard write, no notification).
case "${1:-}" in
region)
    geometry=$(slurp -d </dev/null) || exit 0
    ;;
window)
    # Outlines of the windows on every visible (special) workspace, click = pick
    ws=$(hyprctl -j monitors | jq -c '[.[] | .activeWorkspace.id, .specialWorkspace.id]')
    geometry=$(hyprctl -j clients | jq -r --argjson ws "$ws" '
            .[] | select(.mapped and (.hidden | not) and (.workspace.id as $w | $ws | index($w)))
            | "\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])"' \
        | slurp -r) || exit 0
    ;;
output)
    geometry=$(slurp -or </dev/null) || exit 0
    ;;
*)
    echo "usage: $0 region|window|output" >&2
    exit 2
    ;;
esac
[ -n "$geometry" ] || exit 0

# Own copy of the image: Edit still works after something else was copied
image=$(mktemp --suffix=.png) || exit 1
trap 'rm -f "$image"' EXIT
grim -g "$geometry" "$image" || exit 1
wl-copy --type image/png <"$image" || exit 1

# -A waits until the notification is clicked or dismissed (also from history)
action=$(notify-send "Screenshot saved" "Image copied to the clipboard" \
    -a Hyprshot -A default=Edit)
[ "$action" = default ] || exit 0
satty --filename "$image" --copy-command "wl-copy --type image/png" \
    --actions-on-enter save-to-clipboard --early-exit
