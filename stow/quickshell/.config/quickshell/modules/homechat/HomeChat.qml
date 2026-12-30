import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

import qs.components
import qs.config
import qs.services

// Home Assistant chat overlay (README.md). Left: older chats, right: the
// current one with the input below. Everything stateful is in HomeChatService;
// closing this only hides it.
ModalOverlay {
    id: root

    visible: PanelService.isOpen("homechat")
    onCloseRequested: PanelService.close("homechat")

    onVisibleChanged: {
        if (!visible) return;
        chat.follow = true;
        input.forceActiveFocus();
    }

    cardWidth: HomeChatService.installed ? Math.min(1000, root.width - 80) : 440
    spacing: 12

    function send() {
        if (!HomeChatService.prompt(input.text)) return;
        input.text = "";
        chat.follow = true;
    }

    function stepChat(step) {
        const list = HomeChatService.sessions;
        if (list.length === 0) return;
        const current = list.findIndex(s => s.path === HomeChatService.sessionFile);
        const next = current < 0 ? 0 : Math.max(0, Math.min(list.length - 1, current + step));
        HomeChatService.openChat(list[next].path);
    }

    // Model output: no remote images (they would load on their own)
    function markdown(text) { return text.replace(/!\[/g, "[").replace(/<img/gi, "&lt;img") }

    // ── Header ──
    RowLayout {
        Layout.fillWidth: true
        spacing: 10

        StyledText {
            text: "\uF015"    // house
            color: Theme.mainAccent
            font.pixelSize: Theme.fontSize.xl
        }

        StyledText {
            text: "Home Assistant"
            font.bold: true
        }

        DotsSpinner {
            visible: HomeChatService.busy && !HomeChatService.question
            font.pixelSize: Theme.fontSize.sm
        }

        Item { Layout.fillWidth: true }

        GhostButton {
            visible: HomeChatService.busy
            exclusiveGrab: true
            text: "Stop"
            contentColor: Theme.red
            onClicked: HomeChatService.abort()
        }

        GhostButton {
            visible: HomeChatService.installed && !HomeChatService.busy
            exclusiveGrab: true
            text: "+ New"
            onClicked: { HomeChatService.newChat(); input.forceActiveFocus(); }
        }
    }

    // ── Not installed: one-click install ──
    StyledText {
        visible: !HomeChatService.installed
        Layout.fillWidth: true
        text: "The Home Assistant chat isn't set up yet. It needs pi and the URL of your Home Assistant MCP server."
        wrapMode: Text.WordWrap
    }

    GhostButton {
        visible: !HomeChatService.installed
        Layout.fillWidth: true
        implicitHeight: 36
        exclusiveGrab: true
        icon: HomeChatService.installing ? "" : "\uF019"
        text: HomeChatService.installing ? "Installing… (see terminal)" : "Install"
        iconSize: Theme.fontSize.sm
        textSize: Theme.fontSize.lg
        bold: true
        idleColor: Theme.mainAccentSubtle
        hoverColor: Theme.alpha(Theme.mainAccent, 0.3)
        contentColor: Theme.mainAccent
        onClicked: HomeChatService.install()
    }

    RowLayout {
        visible: HomeChatService.installed
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(560, root.height - 260)
        spacing: 12

        // ── Older chats ──
        ListView {
            Layout.preferredWidth: 230
            Layout.fillHeight: true
            clip: true
            spacing: 2
            model: HomeChatService.sessions
            opacity: HomeChatService.busy ? 0.5 : 1   // no switching mid-run

            ScrollIndicator.vertical: ScrollIndicator {}

            delegate: Rectangle {
                id: row

                required property var modelData

                width: ListView.view.width
                implicitHeight: 46
                radius: Theme.radius.md
                color: modelData.path === HomeChatService.sessionFile ? Theme.mainAccentSubtle
                     : rowMouse.containsMouse ? Theme.hoverOverlay : "transparent"

                MouseArea {
                    id: rowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        HomeChatService.openChat(row.modelData.path);
                        chat.follow = true;
                        input.forceActiveFocus();
                    }
                }

                Column {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.margins: 10
                    spacing: 2

                    StyledText {
                        width: parent.width
                        text: row.modelData.title
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        font.pixelSize: Theme.fontSize.md
                    }

                    StyledText {
                        text: Qt.formatDateTime(new Date(row.modelData.time), "dd.MM. - HH:mm")
                        color: Theme.dimForeground
                        font.pixelSize: Theme.fontSize.xs
                    }
                }
            }
        }

        // ── Current chat ──
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radius.md
            color: Theme.hoverOverlay

            StyledText {
                visible: HomeChatService.messages.count === 0
                anchors.centerIn: parent
                text: "What should your home do?"
                color: Theme.dimForeground
                font.pixelSize: Theme.fontSize.base
            }

            Flickable {
                id: chat

                // Stick to the end until the user scrolls up
                property bool follow: true

                function toEnd() { contentY = Math.max(0, contentHeight - height) }

                anchors.fill: parent
                anchors.margins: 14
                clip: true
                contentWidth: width
                contentHeight: rows.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                onContentHeightChanged: if (follow) toEnd()
                onHeightChanged: if (follow) toEnd()
                onMovementEnded: follow = contentY >= contentHeight - height - 20

                ScrollIndicator.vertical: ScrollIndicator {}

                Column {
                    id: rows
                    width: chat.width - 10
                    spacing: 10

                    Repeater {
                        model: HomeChatService.messages

                        delegate: Item {
                            id: message

                            required property string kind
                            required property string text
                            required property string status

                            readonly property bool isUser: kind === "user"
                            readonly property bool isTool: kind === "tool"

                            width: rows.width
                            implicitHeight: bubble.height

                            Rectangle {
                                id: bubble
                                readonly property int pad: message.isUser ? 10 : 0
                                anchors.right: message.isUser ? parent.right : undefined
                                width: body.width + pad * 2
                                height: body.implicitHeight + pad * 1.4
                                radius: Theme.radius.lg
                                color: message.isUser ? Theme.mainAccentSubtle : "transparent"

                                // TextEdit: the answer can be selected and copied
                                TextEdit {
                                    id: body
                                    anchors.centerIn: parent
                                    width: message.isUser
                                        ? Math.min(implicitWidth, message.width * 0.8) : message.width
                                    readOnly: true
                                    selectByMouse: true
                                    wrapMode: TextEdit.Wrap
                                    textFormat: message.kind === "assistant" ? TextEdit.MarkdownText : TextEdit.PlainText
                                    text: message.kind === "assistant" ? root.markdown(message.text)
                                        : !message.isTool ? message.text
                                        : (message.status === "running" ? "… " : message.status === "error" ? "✗ " : "✓ ")
                                            + message.text
                                    color: message.kind === "error" || message.status === "error" ? Theme.red
                                         : message.isTool || message.kind === "info" ? Theme.dimForeground
                                         : Theme.foreground
                                    selectionColor: Theme.mainAccent
                                    selectedTextColor: Theme.background
                                    font.family: Theme.fontFamily
                                    font.pixelSize: message.isTool ? Theme.fontSize.sm : Theme.fontSize.base
                                    onLinkActivated: link => { if (/^https?:/.test(link)) Apps.openUrl(link) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ── Question from the guard: nothing changes before the click ──
    Rectangle {
        id: questionBox
        readonly property var question: HomeChatService.question
        visible: HomeChatService.installed && question !== null
        Layout.fillWidth: true
        implicitHeight: questionBody.implicitHeight + 24
        radius: Theme.radius.md
        color: Theme.alpha(Theme.yellow, 0.12)

        onVisibleChanged: {
            questionInput.text = "";
            if (visible && question?.method === "input") questionInput.forceActiveFocus();
            else input.forceActiveFocus();
        }

        ColumnLayout {
            id: questionBody
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: 12
            spacing: 8

            StyledText {
                Layout.fillWidth: true
                text: questionBox.question?.title ?? ""
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font { pixelSize: Theme.fontSize.base; bold: true }
            }

            Flickable {
                visible: details.text !== ""
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(150, details.implicitHeight)
                clip: true
                contentHeight: details.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                ScrollIndicator.vertical: ScrollIndicator {}

                StyledText {
                    id: details
                    width: parent.width
                    text: questionBox.question?.message ?? ""
                    textFormat: Text.PlainText
                    wrapMode: Text.WrapAnywhere
                    color: Theme.fadedForeground
                    font.pixelSize: Theme.fontSize.sm
                }
            }

            TextField {
                id: questionInput
                visible: questionBox.question?.method === "input"
                Layout.fillWidth: true
                color: Theme.foreground
                font { family: Theme.fontFamily; pixelSize: Theme.fontSize.base }
                background: Rectangle { color: Theme.hoverOverlay; radius: Theme.radius.sm }
                onAccepted: HomeChatService.answer({ value: text })
                Keys.onPressed: event => {
                    const shift = event.modifiers & Qt.ShiftModifier;
                    const ctrl = event.modifiers & Qt.ControlModifier;
                    if (shift && (event.key === Qt.Key_Insert || (ctrl && event.key === Qt.Key_V))) {
                        paste();
                        event.accepted = true;
                    }
                }
            }

            Flow {
                Layout.fillWidth: true
                spacing: 8

                Repeater {
                    model: {
                        const q = questionBox.question;
                        if (!q) return [];
                        if (q.method === "confirm")
                            return [{ label: "Allow", reply: { confirmed: true } },
                                    { label: "Decline", reply: { confirmed: false } }];
                        return q.options.map(o => ({ label: o, reply: { value: o } }))
                                .concat([{ label: "Cancel", reply: { cancelled: true } }]);
                    }

                    delegate: GhostButton {
                        required property var modelData
                        exclusiveGrab: true
                        text: modelData.label
                        textSize: Theme.fontSize.md
                        hPadding: 14
                        idleColor: Theme.hoverOverlay
                        hoverColor: Theme.mainAccentSubtle
                        contentColor: Theme.foreground
                        onClicked: HomeChatService.answer(modelData.reply)
                    }
                }
            }
        }
    }

    // ── Input ──
    Rectangle {
        visible: HomeChatService.installed
        Layout.fillWidth: true
        implicitHeight: Math.min(140, Math.max(40, input.implicitHeight + 8))
        radius: Theme.radius.md
        color: Theme.hoverOverlay

        ScrollView {
            anchors.fill: parent
            anchors.margins: 4

            TextArea {
                id: input
                background: null
                placeholderText: HomeChatService.busy ? "Add something…" : "Ask or tell your home…"
                placeholderTextColor: Theme.dimForeground
                color: Theme.foreground
                wrapMode: TextArea.Wrap
                textFormat: TextEdit.PlainText
                font { family: Theme.fontFamily; pixelSize: Theme.fontSize.base }

                Keys.onPressed: event => {
                    const ctrl = event.modifiers & Qt.ControlModifier;
                    const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter;
                    if (event.key === Qt.Key_Escape)
                        PanelService.close("homechat");
                    else if (enter && !(event.modifiers & Qt.ShiftModifier))
                        root.send();
                    else if (ctrl && event.key === Qt.Key_N)
                        HomeChatService.newChat();
                    else if (ctrl && event.key === Qt.Key_J)
                        root.stepChat(1);
                    else if (ctrl && event.key === Qt.Key_K)
                        root.stepChat(-1);
                    else if (ctrl && event.key === Qt.Key_S)
                        HomeChatService.abort();
                    else if (ctrl && event.key === Qt.Key_T)
                        HomeChatService.openInTerminal();
                    else if ((event.modifiers & Qt.ShiftModifier) && (event.key === Qt.Key_Insert || (ctrl && event.key === Qt.Key_V)))
                        paste();
                    else
                        return;
                    event.accepted = true;
                }
            }
        }
    }

    // ── Footer ──
    StyledText {
        visible: HomeChatService.installed
        text: "Enter send · Ctrl+N new · Ctrl+J/K switch chat · Ctrl+S stop · Ctrl+T terminal · Esc hide"
        color: Theme.dimForeground
        font.pixelSize: Theme.fontSize.sm
    }
}
