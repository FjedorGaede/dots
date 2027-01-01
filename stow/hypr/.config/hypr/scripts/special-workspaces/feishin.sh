#!/bin/bash
# Feishin (music player); window rules put it on special workspace "feishin".
if hyprctl clients -j | jq -e 'any(.[]; .class == "feishin")' > /dev/null; then
  hyprctl dispatch 'hl.dsp.workspace.toggle_special("feishin")'
else
  # Not running, or hidden in the tray (single instance → shows its window)
  feishin &
fi
