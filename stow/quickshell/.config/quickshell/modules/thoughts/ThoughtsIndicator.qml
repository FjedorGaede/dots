import QtQuick
import QtQuick.Layouts

import qs.components
import qs.config
import qs.services

// Bar widget while a thought is recorded: bubbling bars (your loudness) +
// time │ pause/resume, stop, discard. Afterwards three dots until the
// transcript is there.
RowLayout {
    id: root

    readonly property bool paused: ThoughtsService.phase === "paused"

    visible: ThoughtsService.active || ThoughtsService.transcribing
    spacing: 0

    // Discard deletes the recording → second click within 3 s confirms
    property bool confirming: false
    Timer {
        id: confirmReset
        interval: 3000
        onTriggered: root.confirming = false
    }
    Connections {
        target: ThoughtsService
        function onPhaseChanged() { root.confirming = false }
    }

    // Same base line height as BarButton → the pill keeps the bar's pill height
    FontMetrics {
        id: lineMetrics
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSize.lg
    }
    readonly property int lineHeight: Math.ceil(lineMetrics.height)

    component Control: Rectangle {
        id: control
        property string glyph: ""
        property color glyphColor: Theme.foreground
        signal clicked()

        implicitWidth: 22
        implicitHeight: root.lineHeight
        radius: Theme.radius.xs
        color: hover.hovered ? Theme.hoverOverlay : "transparent"

        StyledText {
            anchors.centerIn: parent
            text: control.glyph
            color: control.glyphColor
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize.xs
        }

        HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: control.clicked() }
    }

    // ── Recording ──
    Row {
        id: bars
        visible: ThoughtsService.active
        spacing: 2
        Layout.preferredHeight: root.lineHeight

        // Middle bars tallest, a bit of randomness per loudness tick
        readonly property var shape: [0.55, 0.85, 1, 0.8, 0.5]
        property var heights: [0, 0, 0, 0, 0]

        Connections {
            target: ThoughtsService
            function onLevelChanged() {
                bars.heights = bars.shape.map(s =>
                    ThoughtsService.level * s * (0.6 + 0.4 * Math.random()));
            }
        }

        Repeater {
            model: 5
            Rectangle {
                required property int index
                anchors.verticalCenter: parent.verticalCenter
                width: 3
                radius: 1.5
                height: 3 + (root.lineHeight - 3) * bars.heights[index]
                color: root.paused ? Theme.yellow : Theme.mainAccent
                Behavior on height { NumberAnimation { duration: 90; easing.type: Easing.OutQuad } }
            }
        }

        // Breathes even while you're silent: visibly still recording
        SequentialAnimation on opacity {
            running: bars.visible && !root.paused
            loops: Animation.Infinite
            NumberAnimation { to: 0.55; duration: 900; easing.type: Easing.InOutQuad }
            NumberAnimation { to: 1.0; duration: 900; easing.type: Easing.InOutQuad }
        }
    }

    StyledText {
        visible: ThoughtsService.active
        Layout.leftMargin: 7
        text: ThoughtsService.formatElapsed(ThoughtsService.elapsed)
        color: root.paused ? Theme.yellow : Theme.foreground
        font.pixelSize: Theme.fontSize.base
        font.features: { "tnum": 1 }
    }

    VerticalDivider {
        visible: ThoughtsService.active
        Layout.fillHeight: false
        Layout.preferredHeight: 12
        Layout.leftMargin: 8
        Layout.rightMargin: 4
        implicitWidth: 1
        dividerColor: Theme.alpha(Theme.foreground, 0.2)
    }

    Control {
        visible: ThoughtsService.active
        glyph: root.paused ? "\uF04B" : "\uF04C"   // play / pause
        onClicked: ThoughtsService.togglePause()
    }

    Control {
        visible: ThoughtsService.active
        Layout.leftMargin: 2
        glyph: "\uF04D"   // stop
        glyphColor: Theme.mainAccent
        onClicked: ThoughtsService.stop()
    }

    Control {
        visible: ThoughtsService.active
        Layout.leftMargin: 2
        glyph: root.confirming ? "\uF00C" : "\uF1F8"   // check / trash
        glyphColor: root.confirming ? Theme.red : Theme.dimForeground
        onClicked: {
            if (root.confirming) {
                ThoughtsService.discard();
                return;
            }
            root.confirming = true;
            confirmReset.restart();
        }
    }

    // ── Transcribing ──
    Row {
        id: dots
        visible: ThoughtsService.transcribing && !ThoughtsService.active
        spacing: 4
        Layout.preferredHeight: root.lineHeight
        property int current: 0

        Timer {
            interval: 220
            repeat: true
            running: dots.visible
            onTriggered: dots.current = (dots.current + 1) % 3
        }

        Repeater {
            model: 3
            Rectangle {
                required property int index
                anchors.verticalCenter: parent.verticalCenter
                width: 5
                height: 5
                radius: 2.5
                color: Theme.mainAccent
                scale: dots.current === index ? 1.5 : 1
                Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutQuad } }
            }
        }
    }
}
