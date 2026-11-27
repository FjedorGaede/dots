#!/usr/bin/env bash
# setup: ntfy — run via 'dots setup ntfy'
#
# Push notifications from the homelab ntfy server (ntfy.birkenhügel.de) on
# this desktop. The ntfy CLI subscribes to the topics and shows each message
# via notify-send → the quickshell notification server (toast + bell).
#
#   - ntfysh-bin (AUR): ntfy binary + systemd user unit ntfy-client.service
#   - ~/.config/ntfy/client.yml: server, access token, topics. Holds a secret,
#     so it is written here per machine and never lives in the repo (mode 600).
#   - ntfy-client.service enabled in the user session
#
# Not every machine wants homelab pushes: the bar shows this step as open,
# hide it with 'dots setup --ignore ntfy'. Idempotent — re-run to change
# token or topics.
#
#   setup.sh status   exit 0 when configured and the service is enabled
set -euo pipefail

HOST="https://ntfy.xn--birkenhgel-geb.de"   # ntfy.birkenhügel.de (punycode)
CONF="$HOME/.config/ntfy/client.yml"

configured() {
    command -v ntfy >/dev/null 2>&1 &&
        [ -f "$CONF" ] && grep -q '^subscribe:' "$CONF" &&
        systemctl --user is-enabled --quiet ntfy-client.service 2>/dev/null
}

if [ "${1:-}" = status ]; then
    if configured; then
        topics="$(grep -c '^  - topic:' "$CONF" || true)"
        echo "subscribed ($topics topic$([ "$topics" != 1 ] && echo s))"
        exit 0
    fi
    echo "homelab push notifications — not set up"
    exit 1
fi

if command -v ntfy >/dev/null 2>&1; then
    echo "ntfy already installed"
else
    yay -S --needed --noconfirm ntfysh-bin
fi

# Token: ntfy web UI → Account → Access tokens. Checked against the server
# before anything is written. A re-run keeps the saved token if it still works.
saved="$(awk '/^default-token:/ {print $2}' "$CONF" 2>/dev/null || true)"
while :; do
    if [ -n "$saved" ]; then
        token="$saved"; saved=""
    else
        token="$(gum input --password --placeholder "tk_…" --header "ntfy access token (web UI → Account → Access tokens)")"
    fi
    [ -n "$token" ] || { echo "no token — aborted"; exit 1; }
    code="$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$HOST/v1/account")"
    if [ "$code" = 200 ]; then
        user="$(curl -s -H "Authorization: Bearer $token" "$HOST/v1/account" |
            python3 -c 'import json, sys; print(json.load(sys.stdin).get("username", "?"))')"
        echo "token ok (user: $user)"
        break
    fi
    echo "token rejected (HTTP $code) — try again"
done

# Pre-fill with the current topics (re-run) or the account's reserved ones
current="$(grep '^  - topic:' "$CONF" 2>/dev/null | awk '{print $3}' | paste -sd, || true)"
if [ -z "$current" ]; then
    current="$(curl -s -H "Authorization: Bearer $token" "$HOST/v1/account" |
        python3 -c 'import json, sys; print(",".join(r["topic"] for r in json.load(sys.stdin).get("reservations") or []))' || true)"
fi
topics="$(gum input --value "$current" --placeholder "homelab,backups" --header "Topics (comma-separated)")"
IFS=, read -ra list <<< "${topics// /}"
[ "${#list[@]}" -gt 0 ] || { echo "no topics — aborted"; exit 1; }

for t in "${list[@]}"; do
    code="$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" "$HOST/$t/json?poll=1&since=1s")"
    [ "$code" = 200 ] || { echo "no read access to topic '$t' (HTTP $code) — aborted"; exit 1; }
done

# Official ntfy icon (the web app's PWA icon, from the upstream repo) —
# shown on every toast instead of the generic bell
ICON="$HOME/.local/share/icons/hicolor/192x192/apps/ntfy.png"
mkdir -p "$(dirname "$ICON")"
curl -sf -o "$ICON" "https://raw.githubusercontent.com/binwiederhier/ntfy/main/web/public/static/images/pwa-192x192.png" || echo "icon download failed — toasts use the bell"

mkdir -p "$(dirname "$CONF")"
[ -f "$CONF" ] && cp "$CONF" "$CONF.bak"
umask 077
{
    echo "# written by 'dots setup ntfy' — re-run it to change token or topics"
    echo "default-host: $HOST"
    echo "default-token: $token"
    echo "subscribe:"
    # Without a command the client only prints the JSON to stdout → hand each
    # message to notify-send (quickshell toast). ntfy runs it via 'sh -c'.
    for t in "${list[@]}"; do
        echo "  - topic: $t"
        # shellcheck disable=SC2016  # expanded by ntfy's sh, not here
        printf '    command: %s\n' \
            \''notify-send -a ntfy -i "$HOME/.local/share/icons/hicolor/192x192/apps/ntfy.png" -u "$(case "$NTFY_PRIORITY" in 5) echo critical;; 1|2) echo low;; *) echo normal;; esac)" "${NTFY_TITLE:-$NTFY_TOPIC}" "$NTFY_MESSAGE"'\'
    done
} > "$CONF"
chmod 600 "$CONF"
echo "wrote $CONF (${#list[@]} topics)"

systemctl --user enable ntfy-client.service >/dev/null 2>&1
systemctl --user restart ntfy-client.service
sleep 1
if systemctl --user is-active --quiet ntfy-client.service; then
    echo "✔ ntfy-client running — test: curl -H 'Authorization: Bearer <token>' -d hi $HOST/${list[0]}"
else
    echo "ntfy-client failed — see: journalctl --user -u ntfy-client -n 30"
    exit 1
fi
