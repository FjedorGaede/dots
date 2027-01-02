pragma Singleton
import QtQuick
import Quickshell

// Filesystem locations used by the shell, in ONE place.
Singleton {
    id: root

    // NB: StandardPaths.homeLocation is undefined in QML — use $HOME directly
    readonly property string home: Quickshell.env("HOME")
    readonly property string cache: root.home + "/.cache"

    // pywal scheme (Theme.qml watches it)
    readonly property string walColors: root.cache + "/wal/colors.json"
    // Main accent, one #rrggbb line written by `dots theme` (Theme.qml watches it)
    readonly property string walAccent: root.cache + "/wal/accent"

    // Stay-awake state (persists across reloads; read by StayAwakeService)
    readonly property string stayAwakeFlag: root.cache + "/quickshell/stay-awake.json"

    // Notification state (do-not-disturb), NotificationService
    readonly property string notificationsState: root.cache + "/quickshell/notifications.json"

    // Calendar events JSON written by scripts/gcal-sync.py (CalendarService)
    readonly property string calendarEvents: root.cache + "/quickshell/calendar-events.json"
    // Bar announcements hidden via right-click ({ "<event id>": <event end ms> })
    readonly property string calendarDismissed: root.cache + "/quickshell/calendar-dismissed.json"
    // Calendar settings: which calendars are shown ({ "<google id>": bool })
    readonly property string calendarVisibility: root.home + "/.local/share/quickshell/calendar-visibility.json"

    // dots repo + CLI — not on quickshell's PATH (only the shell rc adds it)
    readonly property string dotsDir: root.home + "/dots"
    readonly property string dotsCli: root.dotsDir + "/dots-cli/bin/dots"

    // Screen recordings (RecorderService; created on first recording)
    readonly property string recordings: root.home + "/Videos/Recordings"
    // Recorder setup (mode, audio, camera) + webcam bubble size/position (RecorderService)
    readonly property string recorderState: root.cache + "/quickshell/recorder.json"
    // Voice thoughts: one folder per recording (ThoughtsService, created on first use)
    readonly property string thoughts: root.home + "/.local/share/thoughts"
    // Insta360 webcam: last AI mode + gimbal presets (Insta360Service)
    readonly property string insta360State: root.cache + "/quickshell/insta360.json"

    // Machine-local monitor rules saved by DisplaysMenu (not in git;
    // hypr/monitors.lua loads it — keep the path in sync there)
    readonly property string monitorOverrides: root.home + "/.local/state/hypr/monitors.lua"
    // Main monitor (one line: its description), DisplaysMenu → read by
    // hypr/workspaces.lua — keep the path in sync there
    readonly property string mainMonitor: root.home + "/.local/state/hypr/main-monitor"

    // Accent export for hyprlock (hyprlock.conf sources this exact path — keep it)
    readonly property string themeCache: root.cache + "/quickshell-theme"
    readonly property string hyprlockConf: root.themeCache + "/hyprlock.conf"
}
