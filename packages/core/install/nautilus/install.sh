#!/usr/bin/env bash
# install: nautilus (category: core)
# Runs on 'dots install core' after the category's packages are installed.
# MUST be idempotent — safe to run again on every install.
#
# Makes nautilus the default file manager (inode/directory).
set -euo pipefail

APPS_DIR="$HOME/.local/share/applications"

# left over from the yazi setup that nautilus replaced
rm -f "$APPS_DIR/yazi-ghostty.desktop"
update-desktop-database "$APPS_DIR" 2>/dev/null || true

xdg-mime default org.gnome.Nautilus.desktop inode/directory

echo "nautilus set as default file manager"
