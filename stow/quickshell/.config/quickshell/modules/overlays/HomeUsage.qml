import QtQuick
import QtQuick.Layouts

import qs.components
import qs.config
import qs.services

// "Usage" card in the Home menu: Anthropic, OpenAI, OpenRouter, Antigravity.
// Data: services/AiUsageService.qml.
Rectangle {
    id: card

    property real uiScale: 1.0
    function s(px) { return Math.max(1, Math.round(px * uiScale)) }

    readonly property var a: AiUsageService.anthropic
    readonly property var oa: AiUsageService.openai
    readonly property var o: AiUsageService.openrouter
    readonly property var g: AiUsageService.antigravity

    // Only providers with credentials in Pi's auth.json are reported
    readonly property bool hasA: a.ok !== undefined
    readonly property bool hasOA: oa.ok !== undefined
    readonly property bool hasO: o.ok !== undefined
    readonly property bool hasG: g.ok !== undefined

    readonly property var unknown: AiUsageService.unknown

    visible: hasA || hasOA || hasO || hasG || unknown.length > 0
    Layout.fillWidth: true
    implicitHeight: col.implicitHeight + s(48)
    radius: s(16)
    color: Theme.alpha(Theme.foreground, 0.045)
    border.width: 1
    border.color: Theme.alpha(Theme.foreground, 0.11)

    function levelColor(p) {
        return p >= 90 ? Theme.error : p >= 70 ? Theme.warning : Theme.mainAccent
    }

    // "2h 05m" / "3d 4h"; a reset in the past means the window has not
    // restarted yet — say so instead of a negative time
    function resetText(iso) {
        if (!iso) return ""
        const s = (new Date(iso).getTime() - Date.now()) / 1000
        if (s <= 0) return "reset pending"
        const m = Math.floor(s / 60)
        if (m >= 1440) return Math.floor(m / 1440) + "d " + Math.floor(m % 1440 / 60) + "h"
        return Math.floor(m / 60) + "h " + String(m % 60).padStart(2, "0") + "m"
    }

    function money(v, cur) {
        return (cur === "EUR" ? "€" : "$") + v.toFixed(2)
    }

    // One limit window: label + reset countdown, percent, progress bar
    component Window: ColumnLayout {
        id: w
        property string label
        property var win
        property string subNote: ""
        visible: !!win && win.percent !== null
        Layout.fillWidth: true
        spacing: card.s(6)

        RowLayout {
            Layout.fillWidth: true
            spacing: card.s(10)
            StyledText {
                readonly property string suffix: w.subNote !== ""
                    ? " · " + w.subNote
                    : (!!w.win && !!w.win.resetsAt ? " · " + card.resetText(w.win.resetsAt) : "")
                text: w.label + suffix
                color: Theme.dimForeground
                font.pixelSize: card.s(14)
                Layout.fillWidth: true
                elide: Text.ElideRight
            }
            StyledText {
                text: w.win ? Math.round(w.win.percent) + "%" : ""
                color: w.win ? card.levelColor(w.win.percent) : Theme.foreground
                font.pixelSize: card.s(15)
                font.bold: true
            }
        }
        ProgressBar {
            Layout.fillWidth: true
            height: card.s(9)
            backgroundColor: Theme.alpha(Theme.foreground, 0.12)
            fillColor: w.win ? card.levelColor(w.win.percent) : Theme.mainAccent
            percent: w.win ? Math.round(w.win.percent) : 0
        }
    }

    component Title: RowLayout {
        property string text
        property string note
        property color noteColor: Theme.dimForeground
        Layout.fillWidth: true
        spacing: card.s(10)
        StyledText {
            text: parent.text
            font.pixelSize: card.s(17)
            font.bold: true
        }
        StyledText {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideRight
            text: parent.note
            color: parent.noteColor
            font.pixelSize: card.s(13)
        }
    }

    component Sep: Rectangle {
        Layout.fillWidth: true
        implicitHeight: 1
        color: Theme.alpha(Theme.foreground, 0.11)
    }

    ColumnLayout {
        id: col
        anchors.fill: parent
        anchors.margins: card.s(24)
        spacing: card.s(14)

        // ── Header ──
        RowLayout {
            Layout.fillWidth: true
            StyledText {
                text: "AI Usage"
                font.pixelSize: card.s(20)
                font.bold: true
                Layout.fillWidth: true
            }
            GhostButton {
                text: "↻"
                textSize: card.s(17)
                implicitHeight: card.s(34)
                idleColor: Theme.alpha(Theme.foreground, 0.07)
                exclusiveGrab: true
                enabled: !AiUsageService.loading
                onClicked: AiUsageService.refresh(true)
            }
        }

        // ── Anthropic ──
        Title {
            visible: card.hasA
            text: "Anthropic"
            note: card.a.ok === false ? card.a.error
                : AiUsageService.loading ? "updating…"
                : (card.a.ok === true && !!card.a.extra
                   ? "Extra " + card.money(card.a.extra.used, card.a.extra.currency)
                     + " / " + card.money(card.a.extra.limit, card.a.extra.currency)
                   : "")
            noteColor: card.a.ok === false ? Theme.warning : Theme.dimForeground
        }
        Window { label: "Session (5h)";  win: card.a.ok ? card.a.session : null }
        Window { label: "Week";          win: card.a.ok ? card.a.weekly : null }
        Window { label: "Week · Sonnet"; win: card.a.ok ? card.a.sonnet : null }
        Window { label: "Week · Opus";   win: card.a.ok ? card.a.opus : null }

        Sep { visible: card.hasA && card.hasOA }

        // ── OpenAI (Codex) ──
        Title {
            visible: card.hasOA
            text: "OpenAI"
            note: card.oa.ok === false ? card.oa.error
                : AiUsageService.loading ? "updating…" : ""
            noteColor: card.oa.ok === false ? Theme.warning : Theme.dimForeground
        }
        Window { label: "Session (5h)"; win: card.oa.ok ? card.oa.session : null }
        Window { label: "Week";         win: card.oa.ok ? card.oa.weekly : null }

        Sep { visible: (card.hasA || card.hasOA) && card.hasO }

        // ── OpenRouter ──
        Title {
            visible: card.hasO
            text: "OpenRouter"
            note: card.o.ok === false ? card.o.error
                : card.o.ok ? card.money(card.o.remaining, "USD") + " left" : ""
            noteColor: card.o.ok === false ? Theme.warning : Theme.dimForeground
        }
        Window {
            label: "Credits used"
            subNote: card.o.ok ? "Today " + card.money(card.o.daily, "USD") : ""
            visible: card.o.ok === true
            win: card.o.ok ? { percent: card.o.total > 0 ? card.o.used / card.o.total * 100 : 0,
                               resetsAt: null } : null
        }

        Sep { visible: (card.hasA || card.hasOA || card.hasO) && card.hasG }

        // ── Antigravity (agy /usage) ──
        Title {
            visible: card.hasG
            text: "Antigravity"
            note: card.g.ok === false ? card.g.error
                : AiUsageService.loading ? "updating…" : ""
            noteColor: card.g.ok === false ? Theme.warning : Theme.dimForeground
        }
        Repeater {
            model: card.g.ok === true && card.g.windows ? card.g.windows : []
            delegate: Window {
                required property var modelData
                label: modelData.label
                win: modelData
            }
        }

        // ── Providers in auth.json that we cannot read usage for ──
        Rectangle {
            visible: card.unknown.length > 0
            Layout.fillWidth: true
            implicitHeight: warn.implicitHeight + 14
            radius: Theme.radius.md
            color: Theme.alpha(Theme.warning, 0.16)
            border.width: 1
            border.color: Theme.alpha(Theme.warning, 0.5)

            StyledText {
                id: warn
                anchors.fill: parent
                anchors.margins: card.s(11)
                wrapMode: Text.WordWrap
                color: Theme.warning
                font.pixelSize: card.s(13)
                text: "Unknown provider" + (card.unknown.length > 1 ? "s" : "") + ": "
                    + card.unknown.join(", ")
                    + " — no usage support yet (scripts/ai-usage.py)"
            }
        }

        // Keep content top-aligned when card stretches to match the left column
        Item { Layout.fillHeight: true }
    }
}
