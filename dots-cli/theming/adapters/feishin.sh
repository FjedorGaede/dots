#!/usr/bin/env bash
# Theme adapter: feishin (music player).
#
# Feishin loads custom themes from ~/.config/feishin/Themes/*.json and watches
# that folder. We render a "wal" theme (selected once in Feishin: Settings →
# General → Theme → "Wal") from ~/.cache/wal/colors.json + the main accent.
# Surfaces and muted text are blends over the wal background. Feishin's config
# dir is not stowed, so the generated file never lands in the repo.

set -euo pipefail

command -v feishin >/dev/null 2>&1 || exit 0   # not installed — nothing to do

themes_dir="${XDG_CONFIG_HOME:-$HOME/.config}/feishin/Themes"
mkdir -p "$themes_dir"

# the temp name doesn't end in .json, so feishin ignores it
tmp="$(mktemp "$themes_dir/.wal.json.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
jq --arg accent "$(cat "$HOME/.cache/wal/accent")" '
    def h2i: ascii_downcase | explode | map(if . >= 97 then . - 87 else . - 48 end) | .[0] * 16 + .[1];
    def rgb: ltrimstr("#") | [.[0:2], .[2:4], .[4:6]] | map(h2i);
    def i2h: [(. / 16 | floor), (. % 16)] | map(if . < 10 then . + 48 else . + 87 end) | implode;
    # mix(a; b; t) = a over b at opacity t
    def mix($a; $b; $t): [($a | rgb), ($b | rgb)] | transpose
        | map((.[0] * $t + .[1] * (1 - $t)) | round | i2h) | "#" + join("");
    def luma: rgb | .[0] * 299 + .[1] * 587 + .[2] * 114;
    # alpha(c; a): "#rrggbb" -> "rgba(r, g, b, a)"
    def alpha($c; $a): "rgba(\($c | rgb | map(tostring) | join(", ")), \($a))";

    .special.background as $bg | .special.foreground as $fg | .colors as $c |
    (($bg | luma) >= 128000) as $light |
    {
        mode: (if $light then "light" else "dark" end),
        extends: (if $light then "defaultLight" else "defaultDark" end),
        colors: {
            primary: $accent,
            background: $bg,
            "background-alternate": mix("#000000"; $bg; (if $light then 0.05 else 0.25 end)),
            surface: mix($fg; $bg; 0.12),
            "surface-foreground": $fg,
            foreground: $fg,
            "foreground-muted": mix($fg; $bg; 0.65),
            "state-error": $c.color1,
            "state-success": $c.color2,
            "state-warning": $c.color3,
            "state-info": $c.color6
        },
        app: {
            "overlay-header": "linear-gradient(transparent 0%, \(alpha($bg; 0.85)) 100%), var(--theme-background-noise)",
            "overlay-subheader": "linear-gradient(180deg, \(alpha($bg; 0.05)) 0%, var(--theme-colors-background) 100%), var(--theme-background-noise)",
            "scrollbar-handle-background": alpha($fg; 0.2),
            "scrollbar-handle-hover-background": alpha($fg; 0.4)
        }
    }
' "$HOME/.cache/wal/colors.json" > "$tmp"

# atomic swap — feishin reloads on change and must never see a half-written file
mv "$tmp" "$themes_dir/wal.json"
