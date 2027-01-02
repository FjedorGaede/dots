import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

import '../../lib/fuzzy.js' as Fuzzy
import qs.components
import qs.config
import qs.services

// Transcript history — centered overlay card like the network device list.
// Lists whispy's accepted dictations and the recorded thoughts
// (modules/thoughts), newest first; Enter / click copies. Tab / the chips
// filter by kind.
// Left: the list (two lines each), right: full text of the selected one.
//
// Search: every typed word must occur in the text (any order, any case), typos
// allowed (Fuzzy.closeWords). Exact hits come first, then the near misses,
// each newest first.
//
// Visibility lives in PanelService ("transcripts"):
// `qs ipc call transcripts toggle / open / close`.
ModalOverlay {
    id: root

    visible: PanelService.isOpen("transcripts")

    // [{ kind, time, text, lower, words, line, stamp }], oldest first
    property var dictations: []
    property var thoughts: []

    readonly property var kinds: [
        { key: "all", label: "All" },
        { key: "dictation", label: "Dictation" },
        { key: "thought", label: "Thoughts" },
    ]
    property string kind: "all"

    // What the filter shows, newest first
    readonly property var entries:
        (root.kind === "dictation" ? root.dictations.slice()
            : root.kind === "thought" ? root.thoughts.slice()
            : root.dictations.concat(root.thoughts)).sort((a, b) => b.time - a.time)

    // Every distinct word in the history: typos are checked once per word
    // instead of once per transcript
    readonly property var vocabulary: {
        const all = new Set();
        for (const e of root.entries) e.words.forEach(w => all.add(w));
        return Array.from(all);
    }

    function cycleKind(step) {
        const i = root.kinds.findIndex(k => k.key === root.kind);
        root.kind = root.kinds[(i + step + root.kinds.length) % root.kinds.length].key;
    }

    readonly property var words:
        searchField.text.toLowerCase().split(/\s+/).filter(w => w)

    // [{ word, close: { nearMiss: true } }] per search word
    readonly property var terms:
        root.words.map(w => ({ word: w, close: Fuzzy.closeWords(w, root.vocabulary) }))

    readonly property var filtered: {
        const terms = root.terms;
        if (terms.length === 0) return root.entries;
        const exact = [], close = [];
        for (const e of root.entries) {
            if (terms.every(t => e.lower.includes(t.word)))
                exact.push(e);
            else if (terms.every(t => e.lower.includes(t.word) || e.words.some(w => t.close[w] === true)))
                close.push(e);
        }
        return exact.concat(close);
    }

    // What to highlight in this entry: the search word itself, or the near
    // misses if it doesn't occur literally
    function hitsIn(entry) {
        if (!entry) return [];
        const out = [];
        for (const t of root.terms) {
            if (entry.lower.includes(t.word)) out.push(t.word);
            else out.push(...entry.words.filter(w => t.close[w] === true));
        }
        return out;
    }

    function escapeHtml(s) {
        return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
                .replace(/\n/g, "<br>");
    }

    // Markup with a colored background behind every search word (needs
    // Text.RichText: StyledText has no background). Matches on
    // the raw text and escapes piece by piece, so "amp" never hits "&amp;".
    function highlight(text, words) {
        if (words.length === 0) return root.escapeHtml(text);
        // Longest first: the regex takes the first alternative that fits
        const alternatives = words.slice().sort((a, b) => b.length - a.length)
            .map(w => w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
        const re = new RegExp("(" + alternatives.join("|") + ")", "gi");
        // split() with a capture group: odd pieces are the matches
        return text.split(re).map((part, i) => i % 2
            ? '<span style="background-color:' + Theme.mainAccent + ";font-weight:bold;color:" + Theme.background
              + '">' + root.escapeHtml(part) + "</span>"
            : root.escapeHtml(part)).join("");
    }

    // List rows show two lines only: if the first match sits further back,
    // start the row shortly before it
    function snippet(line, words) {
        const lower = line.toLowerCase();
        const hits = words.map(w => lower.indexOf(w)).filter(i => i >= 0);
        const first = hits.length ? Math.min(...hits) : 0;
        if (first < 50) return line;
        const start = line.lastIndexOf(" ", first - 25) + 1;
        return start > 0 ? "…" + line.slice(start) : line;
    }

    onVisibleChanged: {
        if (visible) {
            searchField.text = "";
            list.currentIndex = 0;
            list.positionViewAtBeginning();
            searchField.forceActiveFocus();
            log.reload();
            thoughtsProc.running = true;
        }
    }

    onCloseRequested: PanelService.close("transcripts")

    function parse(raw, kind) {
        const out = [];
        for (const line of raw.split("\n")) {
            if (!line) continue;
            let t;
            try {
                t = JSON.parse(line);
            } catch (e) {
                continue; // half-written last line
            }
            if (t.accepted === false || !t.text) continue;
            out.push({
                kind: kind,
                time: t.timestamp,
                text: t.text,
                lower: t.text.toLowerCase(),
                words: Array.from(new Set(Fuzzy.wordsOf(t.text))),
                line: t.text.replace(/\s+/g, " ").trim(),
                stamp: Qt.formatDateTime(new Date(t.timestamp * 1000), "dd.MM. - HH:mm")
            });
        }
        return out;
    }

    function copy(entry) {
        if (!entry) return;
        Quickshell.execDetached(["wl-copy", "--", entry.text]);
        PanelService.close("transcripts");
    }

    function move(step) {
        if (list.count === 0) return;
        list.currentIndex = Math.max(0, Math.min(list.count - 1, list.currentIndex + step));
        list.positionViewAtIndex(list.currentIndex, ListView.Contain);
    }

    function scrollPreview(step) {
        const max = Math.max(0, preview.contentHeight - preview.height);
        preview.contentY = Math.max(0, Math.min(max, preview.contentY + step));
    }

    FileView {
        id: log
        path: Quickshell.env("HOME") + "/.local/state/whispy/transcripts.jsonl"
        printErrors: false   // missing until the first dictation
        onLoaded: root.dictations = root.parse(text(), "dictation")
    }

    Process {
        id: thoughtsProc
        command: ["python3", ThoughtsService.script, "list", Paths.thoughts]
        stdout: StdioCollector {
            onStreamFinished: root.thoughts = root.parse(this.text, "thought")
        }
    }

    cardWidth: Math.min(1100, root.width - 80)
    padding: 18
    spacing: 12

    // ── Header ──
    RowLayout {
        Layout.fillWidth: true
        spacing: 10

        // Same icon as the launcher entry, rendered by dots theme
        // (adapters/icon-transcripts.sh); a theme change restarts quickshell
        Image {
            id: appIcon
            visible: status === Image.Ready
            source: "file://" + Quickshell.env("HOME") + "/.cache/wal/quickshell-transcripts.svg"
            sourceSize: Qt.size(64, 64)
            Layout.preferredWidth: 32
            Layout.preferredHeight: 32
        }

        StyledText {
            visible: !appIcon.visible   // no theme applied yet
            text: "\uF130"    // microphone
            color: Theme.mainAccent
            font.pixelSize: Theme.fontSize.xl
        }

        StyledText {
            text: "Transcripts"
            font { pixelSize: Theme.fontSize.lg; bold: true }
        }

        StyledText {
            text: root.filtered.length + " / " + root.entries.length
            color: Theme.dimForeground
            font.pixelSize: Theme.fontSize.sm
        }

        Item { Layout.fillWidth: true }

        Repeater {
            model: root.kinds
            delegate: Rectangle {
                id: chip
                required property var modelData
                readonly property bool current: root.kind === modelData.key

                implicitWidth: chipLabel.implicitWidth + 20
                implicitHeight: 26
                radius: Theme.radius.md
                color: current ? Theme.mainAccentSubtle
                     : chipMouse.containsMouse ? Theme.hoverOverlay : "transparent"

                StyledText {
                    id: chipLabel
                    anchors.centerIn: parent
                    text: chip.modelData.label
                    color: chip.current ? Theme.mainAccent : Theme.dimForeground
                    font.pixelSize: Theme.fontSize.md
                }

                MouseArea {
                    id: chipMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.kind = chip.modelData.key
                }
            }
        }
    }

    // ── Search ──
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 36
        radius: Theme.radius.md
        color: searchField.activeFocus ? Theme.hoverOverlay : Theme.mainAccentSubtle

        TextField {
            id: searchField
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            background: null
            placeholderText: "Search transcripts…"
            placeholderTextColor: Theme.dimForeground
            color: Theme.foreground
            font { family: Theme.fontFamily; pixelSize: Theme.fontSize.base }
            selectByMouse: true

            Keys.onPressed: event => {
                const ctrl = event.modifiers & Qt.ControlModifier;
                if (event.key === Qt.Key_Escape)
                    PanelService.close("transcripts");
                else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                    root.copy(root.filtered[list.currentIndex]);
                else if (event.key === Qt.Key_Tab)
                    root.cycleKind(1);
                else if (event.key === Qt.Key_Backtab)
                    root.cycleKind(-1);
                else if (event.key === Qt.Key_Down || (ctrl && event.key === Qt.Key_J))
                    root.move(1);
                else if (event.key === Qt.Key_Up || (ctrl && event.key === Qt.Key_K))
                    root.move(-1);
                else if (ctrl && event.key === Qt.Key_D)
                    root.scrollPreview(200);
                else if (ctrl && event.key === Qt.Key_U)
                    root.scrollPreview(-200);
                else if (event.key === Qt.Key_PageDown)
                    root.move(8);
                else if (event.key === Qt.Key_PageUp)
                    root.move(-8);
                else
                    return;
                event.accepted = true;
            }
        }
    }

    // ── List + full text ──
    RowLayout {
        visible: root.filtered.length > 0
        Layout.fillWidth: true
        Layout.preferredHeight: 520
        spacing: 12

        ListView {
            id: list
            Layout.preferredWidth: 420
            Layout.fillHeight: true
            clip: true
            spacing: 2
            model: root.filtered
            highlightFollowsCurrentItem: false

            // New search result → select the top match again
            onModelChanged: {
                currentIndex = 0;
                positionViewAtBeginning();
            }

            ScrollIndicator.vertical: ScrollIndicator {}

            delegate: Rectangle {
                id: row

                required property var modelData
                required property int index

                width: list.width
                implicitHeight: 64
                radius: Theme.radius.md
                color: ListView.isCurrentItem ? Theme.mainAccentSubtle
                     : rowHover.hovered ? Theme.hoverOverlay : "transparent"

                HoverHandler {
                    id: rowHover
                    cursorShape: Qt.PointingHandCursor
                }

                MouseArea {
                    anchors.fill: parent
                    // Real mouse movement selects (not onEntered: rows sliding
                    // under a resting mouse would steal the keyboard selection)
                    hoverEnabled: true
                    onPositionChanged: list.currentIndex = row.index
                    onClicked: root.copy(row.modelData)
                }

                ColumnLayout {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 2

                    // RichText ignores maximumLineCount/elide → clip to two lines
                    Item {
                        Layout.fillWidth: true
                        implicitHeight: Math.min(rowText.implicitHeight, Math.ceil(rowMetrics.lineSpacing * 2))
                        clip: true

                        FontMetrics {
                            id: rowMetrics
                            font: rowText.font
                        }

                        StyledText {
                            id: rowText
                            width: parent.width
                            readonly property var hits: root.hitsIn(row.modelData)
                            text: root.highlight(root.snippet(row.modelData.line, hits), hits)
                            textFormat: Text.RichText
                            font.pixelSize: Theme.fontSize.base
                            wrapMode: Text.Wrap
                        }
                    }

                    StyledText {
                        // lightbulb = a recorded thought
                        text: (row.modelData.kind === "thought" ? "\uF0EB  " : "") + row.modelData.stamp
                        color: Theme.dimForeground
                        font.pixelSize: Theme.fontSize.sm
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radius.md
            color: Theme.hoverOverlay

            Flickable {
                id: preview
                anchors.fill: parent
                anchors.margins: 14
                clip: true
                contentWidth: width
                contentHeight: fullText.implicitHeight
                boundsBehavior: Flickable.StopAtBounds

                ScrollIndicator.vertical: ScrollIndicator {}

                StyledText {
                    id: fullText
                    readonly property var entry: root.filtered[list.currentIndex]
                    width: preview.width
                    text: '<div style="line-height:125%">'
                        + root.highlight(entry?.text ?? "", root.hitsIn(entry)) + "</div>"
                    textFormat: Text.RichText
                    font.pixelSize: Theme.fontSize.base
                    wrapMode: Text.Wrap
                    onTextChanged: preview.contentY = 0
                }
            }
        }
    }

    StyledText {
        visible: root.filtered.length === 0
        text: root.entries.length === 0 ? "no transcripts yet"
                                        : "no transcripts match '" + searchField.text + "'"
        textFormat: Text.PlainText
        color: Theme.dimForeground
        font.pixelSize: Theme.fontSize.md
        Layout.alignment: Qt.AlignHCenter
    }

    // ── Footer ──
    StyledText {
        text: "↑↓ select · Tab filter · Ctrl+D/U scroll text · Enter or click copies · Esc to close"
        color: Theme.dimForeground
        font.pixelSize: Theme.fontSize.sm
    }
}
