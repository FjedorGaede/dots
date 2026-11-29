# Pi coding agent: shared settings without machine-local packages/models.
#
# settings.json is gitignored in stow/pi/.config/pi/agent/settings.json so
# machine-specific installs (e.g. antigravity) and enabledModels never leak
# into the public repo. Only the keys listed below are captured/applied via
# 'dots prefs pi'.
target="$HOME/.config/pi/agent/settings.json"
process="pi"
launch=(pi)
keys=(
    defaultProvider
    defaultModel
    defaultThinkingLevel
    modelThinkingLevels
    theme
    quietStartup
    doubleEscapeAction
    compaction
    shellCommandPrefix
    hideThinkingBlock
    extensions
)
