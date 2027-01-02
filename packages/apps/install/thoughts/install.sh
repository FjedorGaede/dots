#!/usr/bin/env bash
# install: thoughts (category: apps)
# Runs on 'dots install apps' (or --only <name>) after the category's packages.
# MUST be idempotent — safe to run again on every install.
#
# Open-ended voice recordings with a transcript afterwards (Super+F9). Overview:
# stow/quickshell/.config/quickshell/modules/thoughts/README.md.
# Uses the speech model of the dictation app → installs that too if missing.
#
# Re-run any time with:  dots install apps --only thoughts
#
#   install.sh --check   exit 0 if everything is installed, 1 if not (no output)
set -euo pipefail

PACKAGES=(
    python            # thoughts.py
    pipewire-audio    # pw-record
    ffmpeg            # opus encoding
)
DICTATION="$(dirname "$(readlink -f "$0")")/../dictation/install.sh"

if [ "${1:-}" = --check ]; then
    pacman -Q "${PACKAGES[@]}" >/dev/null 2>&1 && "$DICTATION" --check
    exit
fi

if pacman -Q "${PACKAGES[@]}" >/dev/null 2>&1; then
    echo "thoughts packages already installed"
else
    sudo pacman -S --needed --noconfirm "${PACKAGES[@]}"
fi

"$DICTATION" --check || "$DICTATION"

echo "thoughts ready — Super+F9"
