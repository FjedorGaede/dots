#!/usr/bin/env bash
# setup: localsend — run via 'dots setup localsend'
# dots-setup: optional
#
# LocalSend: send files/text to phones and other PCs on the same network.
#
#   - localsend from the CachyOS repo
#   - ufw (active by default on CachyOS) blocks incoming traffic → without
#     these rules other devices neither find this machine nor can send to it.
#     53317/udp = discovery, 53317/tcp = transfer.
#   - PIN: LocalSend has no pairing, anyone on the same network can send a
#     request. "Require PIN" (Settings → Receive) limits that to people who
#     know the PIN. Set by hand in the app: it's a secret, never in the repo.
#
# Also switches on /localsend in pi (receive into a session): the extension
# stow/pi/.config/pi/agent/extensions/localsend.ts only loads with the app.
#
# Opt-in (not every machine needs it): a setup step, not an install script.
# Idempotent — safe to re-run.
#
#   setup.sh status   exit 0 if installed, 1 if not
set -euo pipefail

PORT=53317

if [ "${1:-}" = status ]; then
    if pacman -Q localsend >/dev/null 2>&1; then
        echo "installed"
        exit 0
    fi
    echo "Share files on the local network — not installed"
    exit 1
fi

# Firewall first: status only sees the package, so "installed" should imply
# the rules are there too. 'ufw allow' is idempotent.
if command -v ufw >/dev/null 2>&1 && systemctl is-active --quiet ufw; then
    sudo ufw allow "$PORT/udp" comment localsend-discovery >/dev/null
    sudo ufw allow "$PORT/tcp" comment localsend-transfer >/dev/null
    echo "ufw rules for port $PORT in place"
fi

if pacman -Q localsend >/dev/null 2>&1; then
    echo "localsend already installed"
else
    sudo pacman -S --needed --noconfirm localsend
fi

echo "localsend ready: $(pacman -Q localsend | awk '{print $2}')"
echo "next: open LocalSend → Settings → Receive → turn on 'Require PIN' and set your own PIN"
echo "      without it, anyone on the same network can send you requests"
