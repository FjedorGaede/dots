import QtQuick
import QtQuick.Layouts

import qs.components
import qs.config
import qs.services

ModalOverlay {
    id: homeMenu
    // Open state (+ `qs ipc call home …`, Super+Shift+H) lives in PanelService.
    // Nothing hides this window behind our back (unlike PopupWindow grabs),
    // so a plain binding is enough. One copy per screen (shell.qml); only
    // the one on the screen it was opened on shows.
    visible: PanelService.isOpenOn("home", screen?.name)

    // Two-click confirmation for the destructive actions: first click arms
    // the button (check mark, red), second click executes, 3s later it disarms.
    property string confirming: ""
    onVisibleChanged: {
        if (!visible) confirming = ""
        else {
            AiUsageService.refresh(false)
            Insta360Service.refresh()   // tile only while the camera is plugged in
        }
    }

    Timer {
        id: confirmReset
        interval: 3000
        onTriggered: homeMenu.confirming = ""
    }

    function requestConfirm(action) {
        if (homeMenu.confirming === action) {
            homeMenu.confirming = ""
            return true
        }
        homeMenu.confirming = action
        confirmReset.restart()
        return false
    }

    // Backdrop click, focus-grab loss and Escape all end up here
    onCloseRequested: PanelService.close("home")

    // ── Actions (shared by every tile/row below) ──

    function toggleStayAwake() {
        StayAwakeService.toggle();
        PanelService.close("home"); // coffee cup in the bar is the feedback
    }

    function toggleKeyboard() {
        KeyboardService.toggle();
        PanelService.close("home"); // keyboard icon in the bar is the feedback
    }

    // Menu stays open: the tile + the screen color are the feedback
    function toggleNightLight() {
        NightLightService.toggle();
    }

    function openNetwork() {
        PanelService.toggle("network");
        PanelService.close("home");
    }

    function openDisplays() {
        PanelService.close("home");
        PanelService.open("displays");
    }

    // Opens the recorder menu; while recording it stops instead
    function recordAction() {
        PanelService.close("home");
        if (RecorderService.active)
            RecorderService.stop();
        else
            PanelService.open("recorder");
    }

    function openFlasher() {
        PanelService.close("home");
        PanelService.open("flasher");
    }

    function openWebcam() {
        PanelService.close("home");
        PanelService.open("insta360");
    }

    // Starts a voice thought / stops it; the bar widget is the feedback
    function thoughtsAction() {
        PanelService.close("home");
        ThoughtsService.toggle();
    }

    function openTranscripts() {
        PanelService.close("home");
        PanelService.open("transcripts");
    }

    function openHomeChat() {
        PanelService.close("home");
        PanelService.open("homechat");
    }

    function openSetup() {
        PanelService.close("home");
        PanelService.open("setup");
    }

    function power(key) {
        switch (key) {
        case "lock":     Apps.lock(); break
        case "suspend":  Apps.suspend(); break
        case "logout":   Apps.logout(); break
        case "reboot":   if (homeMenu.requestConfirm("reboot")) Apps.reboot(); break
        case "shutdown": if (homeMenu.requestConfirm("shutdown")) Apps.poweroff(); break
        }
    }

    readonly property var powerActions: [
        { key: "lock",     label: "Lock",      icon: "", color: Theme.mainAccent },
        { key: "suspend",  label: "Suspend",   icon: "", color: Theme.blue },
        { key: "logout",   label: "Log out",   icon: "󰍃", color: Theme.yellow },
        { key: "reboot",   label: "Reboot",    icon: "󰜉", color: Theme.green },
        { key: "shutdown", label: "Shut down", icon: "󰐥", color: Theme.red },
    ]

    function powerArmed(key) { return homeMenu.confirming === key }
    function powerIcon(a)    { return powerArmed(a.key) ? "󰄬" : a.icon }
    function powerColor(a) {
        if (!powerArmed(a.key)) return a.color
        return a.key === "reboot" ? Theme.error : Theme.warning
    }
    function powerLabel(a)   { return powerArmed(a.key) ? "Confirm" : a.label }

    readonly property var toggleFeatures: [
        { key: "stay",  short: "Stay awake",  icon: "\uF0F4",
          on: StayAwakeService.enabled, status: StayAwakeService.enabled ? "On" : "Off",
          color: Theme.mainAccent },
        { key: "kb",    short: "Keyboard",    icon: "\uF11C",
          on: !KeyboardService.disabled, status: KeyboardService.disabled ? "Off" : "On",
          color: Theme.mainAccent },
        { key: "night", short: "Night light", icon: "\uF186",
          on: NightLightService.on, status: NightLightService.on ? "On" : "Off",
          color: Theme.yellow },
    ]

    readonly property var appFeatures: {
        const list = [
            { key: "network", short: "Network", icon: "\uF1EB",
              on: PanelService.isOpen("network"),
              status: PanelService.isOpen("network") ? "Close" : "Scan",
              color: Theme.cyan },
            { key: "displays", short: "Displays", icon: "\uF108",
              on: false, status: "Settings", color: Theme.blue },
            { key: "record", short: "Recording", icon: "\uF03D",
              on: RecorderService.active,
              status: RecorderService.active ? "Stop" : "Start",
              color: Theme.red },
            { key: "thoughts", short: "Thoughts", icon: "\uF0EB",
              on: ThoughtsService.active || ThoughtsService.transcribing,
              status: ThoughtsService.active ? "Stop · " + ThoughtsService.formatElapsed(ThoughtsService.elapsed)
                    : !ThoughtsService.installed ? "Install"
                    : ThoughtsService.transcribing ? "Transcribing" : "Start talking",
              color: Theme.yellow },
            { key: "transcripts", short: "Transcripts", icon: "\uF130",
              on: false, status: "Open", color: Theme.mainAccent },
            { key: "homechat", short: "Home chat", icon: "\uF015",
              on: HomeChatService.busy,
              status: !HomeChatService.installed ? "Install" : HomeChatService.busy ? "Working" : "Open",
              color: Theme.blue },
            { key: "flash", short: "Flash USB", icon: "\uF287",
              on: FlasherService.busy,
              status: FlasherService.busy ? Math.round(FlasherService.progress * 100) + " %" : "Open",
              color: Theme.green },
        ]
        if (Insta360Service.present) {
            list.push({
                key: "webcam", short: "Webcam", icon: "\uF030",
                on: Insta360Service.mode !== "normal",
                status: Insta360Service.mode !== "normal"
                    ? Insta360Service.modes.find(m => m.key === Insta360Service.mode)?.label ?? "Open" : "Open",
                color: Theme.mainAccent
            })
        }
        list.push({
            key: "setup", short: "Setup", icon: "\uF0AD",
            on: false,
            status: SetupService.openSteps.length > 0 ? SetupService.openSteps.length + " open" : "Open",
            color: Theme.cyan
        })
        return list
    }

    function activate(key) {
        switch (key) {
        case "stay":        toggleStayAwake(); break
        case "kb":          toggleKeyboard(); break
        case "night":       toggleNightLight(); break
        case "network":     openNetwork(); break
        case "displays":    openDisplays(); break
        case "record":      recordAction(); break
        case "flash":       openFlasher(); break
        case "setup":       openSetup(); break
        case "webcam":      openWebcam(); break
        case "thoughts":    thoughtsAction(); break
        case "transcripts": openTranscripts(); break
        case "homechat":    openHomeChat(); break
        }
    }

    // Responsive scale from screen logical size (baseline ~1800×1120 → 1.0)
    // so proportions and screen-edge margins hold across laptop & desktop monitors.
    readonly property real uiScale: {
        const w = screen?.width ?? 1600
        const h = screen?.height ?? 1000
        return Math.max(0.65, Math.min(1.06, Math.min(w / 1800, h / 1120)))
    }
    function s(px) { return Math.max(1, Math.round(px * uiScale)) }

    // Bento dashboard: 2-column layout (toggles + 2×4 apps | AI usage) + power dock
    cardWidth: usageCard.visible
        ? Math.round(Math.min((screen?.width ?? 1600) * 0.67, s(1030)))
        : Math.round(Math.min((screen?.width ?? 1600) * 0.47, s(650)))
    cardRadius: s(24)
    borderColor: Theme.alpha(Theme.foreground, 0.22)
    padding: s(36)
    spacing: s(24)

    component SectionLabel: StyledText {
        font.pixelSize: homeMenu.s(13)
        font.bold: true
        font.letterSpacing: 1.5
        color: Theme.dimForeground
        Layout.leftMargin: 2
    }

    component ToggleTile: Rectangle {
        id: tile
        property var f
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        implicitHeight: homeMenu.s(126)
        radius: homeMenu.s(16)
        color: f.on
            ? Theme.alpha(f.color, m.containsMouse ? 0.20 : 0.14)
            : (m.containsMouse ? Theme.alpha(Theme.foreground, 0.08) : Theme.alpha(Theme.foreground, 0.045))
        border.width: 1
        border.color: f.on ? Theme.alpha(f.color, 0.48) : Theme.alpha(Theme.foreground, 0.11)

        Behavior on color { ColorAnimation { duration: Theme.anim.fast } }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: homeMenu.s(18)
            spacing: 0

            RowLayout {
                Layout.fillWidth: true
                Item {
                    implicitWidth: homeMenu.s(30)
                    implicitHeight: homeMenu.s(30)
                    InkGlyph {
                        text: tile.f.icon
                        color: tile.f.on ? tile.f.color : Theme.dimForeground
                        font.pixelSize: homeMenu.s(24)
                    }
                }
                Item { Layout.fillWidth: true }
                Rectangle {
                    implicitWidth: homeMenu.s(11)
                    implicitHeight: homeMenu.s(11)
                    radius: homeMenu.s(6)
                    color: tile.f.on ? tile.f.color : Theme.dimForeground
                }
            }

            Item { Layout.fillHeight: true }

            StyledText {
                Layout.fillWidth: true
                elide: Text.ElideRight
                text: tile.f.short
                font.pixelSize: homeMenu.s(17)
                font.bold: true
            }
            StyledText {
                text: tile.f.status
                color: Theme.dimForeground
                font.pixelSize: homeMenu.s(14)
            }
        }

        MouseArea {
            id: m
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: homeMenu.activate(tile.f.key)
        }
    }

    component AppTile: Rectangle {
        id: app
        property var f
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        implicitHeight: homeMenu.s(84)
        radius: homeMenu.s(14)
        color: f.on
            ? Theme.alpha(f.color, m.containsMouse ? 0.20 : 0.14)
            : (m.containsMouse ? Theme.alpha(Theme.foreground, 0.08) : Theme.alpha(Theme.foreground, 0.045))
        border.width: 1
        border.color: f.on
            ? Theme.alpha(f.color, 0.48)
            : (m.containsMouse ? Theme.alpha(Theme.foreground, 0.12) : "transparent")

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: homeMenu.s(16)
            anchors.rightMargin: homeMenu.s(16)
            spacing: homeMenu.s(15)

            Rectangle {
                implicitWidth: homeMenu.s(48)
                implicitHeight: homeMenu.s(48)
                radius: homeMenu.s(12)
                color: Theme.alpha(app.f.color, 0.16)
                InkGlyph {
                    text: app.f.icon
                    color: app.f.color
                    font.pixelSize: homeMenu.s(22)
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: homeMenu.s(3)
                StyledText {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: app.f.short
                    font.pixelSize: homeMenu.s(17)
                    font.bold: true
                }
                StyledText {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: app.f.status
                    color: app.f.on ? app.f.color : Theme.dimForeground
                    font.pixelSize: homeMenu.s(14)
                    font.bold: app.f.on
                }
            }
        }

        MouseArea {
            id: m
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: homeMenu.activate(app.f.key)
        }
    }

    // ── Main 2-column Bento body ──
    RowLayout {
        Layout.fillWidth: true
        spacing: homeMenu.s(24)

        // Left: Quick Toggles + 2-col Tools & Apps
        ColumnLayout {
            Layout.fillWidth: true
            Layout.preferredWidth: usageCard.visible ? 112 : 100
            Layout.alignment: Qt.AlignTop
            spacing: homeMenu.s(22)

            ColumnLayout {
                Layout.fillWidth: true
                spacing: homeMenu.s(10)
                SectionLabel { text: "QUICK TOGGLES" }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: homeMenu.s(14)
                    Repeater {
                        model: homeMenu.toggleFeatures
                        delegate: ToggleTile {
                            required property var modelData
                            f: modelData
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: homeMenu.s(10)
                SectionLabel { text: "TOOLS & APPS" }
                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    rowSpacing: homeMenu.s(14)
                    columnSpacing: homeMenu.s(14)
                    Repeater {
                        model: homeMenu.appFeatures
                        delegate: AppTile {
                            required property var modelData
                            f: modelData
                        }
                    }
                }
            }
        }

        // Right: AI Usage
        HomeUsage {
            id: usageCard
            uiScale: homeMenu.uiScale
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredWidth: 88
        }
    }

    // ── Bottom Power Dock (colored circular icon chips) ──
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: homeMenu.s(80)
        radius: homeMenu.s(16)
        color: Theme.alpha(Theme.foreground, 0.045)
        border.width: 1
        border.color: Theme.alpha(Theme.foreground, 0.11)

        RowLayout {
            anchors.fill: parent
            anchors.margins: homeMenu.s(10)
            spacing: homeMenu.s(10)

            Repeater {
                model: homeMenu.powerActions
                delegate: Rectangle {
                    id: pb
                    required property var modelData
                    readonly property bool armed: homeMenu.powerArmed(modelData.key)
                    readonly property color accentCol: homeMenu.powerColor(modelData)

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 1
                    radius: homeMenu.s(12)
                    color: armed
                        ? Theme.alpha(accentCol, 0.22)
                        : (pm.containsMouse ? Theme.alpha(accentCol, 0.13) : "transparent")
                    border.width: 1
                    border.color: armed
                        ? accentCol
                        : (pm.containsMouse ? Theme.alpha(accentCol, 0.38) : "transparent")

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: homeMenu.s(12)

                        Rectangle {
                            implicitWidth: homeMenu.s(42)
                            implicitHeight: homeMenu.s(42)
                            radius: homeMenu.s(21)
                            color: (pb.armed || pm.containsMouse)
                                ? pb.accentCol
                                : Theme.alpha(pb.accentCol, 0.20)
                            InkGlyph {
                                text: homeMenu.powerIcon(pb.modelData)
                                color: (pb.armed || pm.containsMouse) ? Theme.black : pb.accentCol
                                font.pixelSize: homeMenu.s(20)
                            }
                        }

                        StyledText {
                            text: homeMenu.powerLabel(pb.modelData)
                            color: pb.armed
                                ? pb.accentCol
                                : (pm.containsMouse ? Theme.foreground : Theme.fadedForeground)
                            font.pixelSize: homeMenu.s(16)
                            font.bold: pb.armed
                        }
                    }

                    MouseArea {
                        id: pm
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: homeMenu.power(pb.modelData.key)
                    }
                }
            }
        }
    }
}
