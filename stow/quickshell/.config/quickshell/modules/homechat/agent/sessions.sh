#!/usr/bin/env bash
# The newest 50 chats, one JSON object per line: { path, time (ms), title }.
# Title = first user message.
cd "$HOME/.local/share/quickshell/homechat" 2>/dev/null || exit 0
find "$PWD" -maxdepth 1 -name '*.jsonl' -printf '%T@\t%p\n' | sort -rn | head -50 |
while IFS=$'\t' read -r time path; do
    jq -cn --arg path "$path" --arg time "$time" '
        first(inputs | select(.type == "message" and .message.role == "user") | .message.content
              | if type == "string" then . else (map(.text // "") | join(" ")) end)
        | { path: $path, time: (($time | tonumber) * 1000 | floor),
            title: (gsub("\\s+"; " ") | .[0:120]) }' "$path" 2>/dev/null
done
exit 0
