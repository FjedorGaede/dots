pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

import qs.config

// Home Assistant chat: owns the pi process (RPC mode, JSON lines over
// stdin/stdout), the current chat and the list of older ones.
// UI + overview: modules/homechat/ (README.md).
//
//   qs ipc call homechat toggle | open | close   (PanelService)
//   qs ipc call homechatctl status
//
// pi starts when the overlay opens and keeps running when it closes, so a
// request finishes in the background. It is stopped after 15 idle minutes;
// the next open resumes the same chat.
Singleton {
    id: root

    // "off" | "idle" | "busy" | "error"
    property string phase: "off"
    readonly property bool busy: root.phase === "busy"
    readonly property bool panelOpen: PanelService.isOpen("homechat")

    // Rows { kind: "user"|"assistant"|"tool"|"error"|"info", text, callId, status }
    readonly property ListModel messages: ListModel {}
    // [{ path, time, title }], newest first
    property var sessions: []
    property string sessionFile: ""
    // Pending question from guard.ts: { id, method, title, message, options } | null
    property var question: null

    readonly property string agentDir: Quickshell.shellPath("modules/homechat/agent")
    readonly property string icon: Quickshell.shellPath("modules/homechat/homeassistant.svg")

    // Commands go out in order. pi handles them concurrently, so after a chat
    // switch the rest waits for its response.
    property var _queue: []
    property bool _ready: false      // process is up
    property string _waitFor: ""     // command whose response we wait for
    property int _row: -1            // assistant row being streamed
    property string _buffer: ""      // its text (flushed by a timer)
    property string _stderr: ""
    property bool _stopping: false

    // ── Commands ──

    function start() {
        if (proc.running || !root.installed) return;
        root._stopping = false;
        root._stderr = "";
        root.phase = "idle";
        // Restarted with a chat on screen → continue it
        const resume = root.sessionFile !== "" && root.messages.count > 0;
        if (resume)
            root._queue = [{ type: "switch_session", sessionPath: root.sessionFile }].concat(root._queue);
        else
            root._queue = root._queue.concat([{ type: "get_state" }]);
        proc.running = true;
    }

    function stop() {
        if (!proc.running) return;
        root._stopping = true;
        proc.running = false;
    }

    function _send(command) {
        root._queue = root._queue.concat([command]);
        root.start();
        root._pump();
    }

    function _pump() {
        while (root._ready && root._waitFor === "" && root._queue.length > 0) {
            const command = root._queue[0];
            root._queue = root._queue.slice(1);
            if (command.type === "switch_session" || command.type === "new_session")
                root._waitFor = command.type;
            proc.write(JSON.stringify(command) + "\n");
        }
    }

    function prompt(text) {
        text = text.trim();
        // A leading "/" would run a pi command instead of reaching the model
        if (!root.installed || text === "" || text.startsWith("/")) return false;
        const command = { type: "prompt", message: text };
        if (root.busy) command.streamingBehavior = "steer";
        root.start();
        root._add("user", text);
        root.phase = "busy";
        root._send(command);
        return true;
    }

    function abort() {
        if (!root.busy) return;
        if (root.question) root.answer({ cancelled: true });
        root._send({ type: "clear_queue" });
        root._send({ type: "abort" });
    }

    function newChat() {
        if (root.busy) return;
        root._clear();
        root.sessionFile = "";
        root._send({ type: "new_session" });
        root._send({ type: "get_state" });
    }

    function openChat(path) {
        if (root.busy || path === root.sessionFile) return;
        root._clear();
        root.sessionFile = path;
        root._send({ type: "switch_session", sessionPath: path });
        root._send({ type: "get_messages" });
    }

    // Same chat, same restrictions, in a terminal. Only one process may write
    // a session file → ours ends, the overlay starts fresh next time.
    function openInTerminal() {
        if (root.busy || root.sessionFile === "" || root.messages.count === 0) return;
        Quickshell.execDetached(["ghostty", "-e", root.agentDir + "/run.sh", "--session", root.sessionFile]);
        root.stop();
        root._clear();
        root.sessionFile = "";
        PanelService.close("homechat");
    }

    // reply: { confirmed } | { value } | { cancelled }
    function answer(reply) {
        if (!root.question) return;
        const id = root.question.id;
        root.question = null;
        root._send(Object.assign({ type: "extension_ui_response", id: id }, reply));
    }

    function refreshSessions() {
        if (!sessionsProc.running) sessionsProc.running = true;
    }

    // ── Rows ──

    function _add(kind, text, callId, status) {
        root.messages.append({ kind: kind, text: text, callId: callId ?? "", status: status ?? "" });
        return root.messages.count - 1;
    }

    function _clear() {
        flush.stop();
        root._row = -1;
        root._buffer = "";
        root.messages.clear();
    }

    function _textOf(content) {
        if (typeof content === "string") return content;
        return (content ?? []).filter(p => p.type === "text").map(p => p.text).join("\n");
    }

    // "mcp__homeassistant__ha_search" → "search"; proxy tools show the real one
    function _toolLabel(name, args) {
        const inner = /ha_call_\w+_tool$/.test(name) ? args?.name : "";
        return (inner || name.replace(/^mcp__homeassistant__/, "")).replace(/^ha_/, "").replace(/_/g, " ");
    }

    function _setToolStatus(callId, status) {
        for (let i = root.messages.count - 1; i >= 0; i--) {
            if (root.messages.get(i).callId !== callId) continue;
            root.messages.setProperty(i, "status", status);
            return;
        }
    }

    function _load(messages) {
        root._clear();
        for (const m of messages) {
            if (m.role === "user") {
                root._add("user", root._textOf(m.content));
            } else if (m.role === "assistant") {
                for (const p of m.content ?? []) {
                    if (p.type === "text" && p.text.trim() !== "") root._add("assistant", p.text);
                    else if (p.type === "toolCall")
                        root._add("tool", root._toolLabel(p.name, p.arguments), p.id, "done");
                }
                if (m.stopReason === "error") root._add("error", m.errorMessage || "Request failed");
            } else if (m.role === "toolResult" && m.isError) {
                root._setToolStatus(m.toolCallId, "error");
            }
        }
    }

    // ── Events ──

    function _handle(line) {
        let e;
        try { e = JSON.parse(line); } catch (err) { return; }

        switch (e.type) {
        case "response": root._onResponse(e); break;
        case "message_update": root._onDelta(e.assistantMessageEvent); break;
        case "message_end":
            if (e.message.role !== "assistant") break;
            if (e.message.stopReason === "error")
                root._add("error", e.message.errorMessage || "Request failed");
            break;
        case "tool_execution_start":
            root._add("tool", root._toolLabel(e.toolName, e.args), e.toolCallId, "running");
            break;
        case "tool_execution_end":
            root._setToolStatus(e.toolCallId, e.isError ? "error" : "done");
            break;
        case "agent_start": root.phase = "busy"; break;
        case "agent_settled": root._onSettled(e.aborted); break;
        case "extension_ui_request": root._onUi(e); break;
        case "extension_error": root._add("error", e.error); break;
        }
    }

    function _onResponse(e) {
        if (e.command === root._waitFor) {
            root._waitFor = "";
            root._pump();
        }
        if (!e.success) {
            root._add("error", e.error || e.command + " failed");
            if (e.command === "prompt") root.phase = "idle";
            return;
        }
        if (e.command === "get_state") root.sessionFile = e.data.sessionFile ?? "";
        else if (e.command === "get_messages") root._load(e.data.messages);
        // Consumed without a run → no agent_settled will come
        else if (e.command === "prompt" && e.data?.disposition === "handled") root.phase = "idle";
    }

    function _onDelta(d) {
        if (d.type === "text_start") {
            root._buffer = "";
            root._row = root._add("assistant", "");
        } else if (d.type === "text_delta" && root._row >= 0) {
            root._buffer += d.delta;
            if (!flush.running) flush.start();
        } else if (d.type === "text_end" && root._row >= 0) {
            flush.stop();
            root.messages.setProperty(root._row, "text", d.content);
            root._row = -1;
        }
    }

    // Markdown is laid out again on every change → not on every token
    Timer {
        id: flush
        interval: 60
        onTriggered: if (root._row >= 0) root.messages.setProperty(root._row, "text", root._buffer)
    }

    function _onSettled(aborted) {
        root.phase = "idle";
        root._row = -1;
        root.question = null;
        if (aborted) root._add("info", "Stopped");
        root.refreshSessions();
        if (root.panelOpen || aborted) return;
        const last = root.messages.count > 0 ? root.messages.get(root.messages.count - 1) : null;
        Apps.notify(last?.kind === "error" ? "Home Assistant: failed" : "Home Assistant: done",
                    (last?.text ?? "").slice(0, 200), root.icon);
    }

    function _onUi(e) {
        if (["confirm", "select", "input"].includes(e.method)) {
            root.question = { id: e.id, method: e.method, title: e.title ?? "",
                              message: e.message ?? "", options: e.options ?? [] };
            if (!root.panelOpen) Apps.notify("Home Assistant needs your OK", e.title ?? "", root.icon);
        } else if (e.method === "editor") {
            root._send({ type: "extension_ui_response", id: e.id, cancelled: true });
        } else if (e.method === "notify" && (e.notifyType === "error" || e.notifyType === "warning")) {
            root._add("error", e.message);
        }
    }

    // ── Processes ──

    Process {
        id: proc
        command: [root.agentDir + "/run.sh", "--mode", "rpc"]
        stdinEnabled: true
        stdout: SplitParser { onRead: line => root._handle(line) }
        stderr: SplitParser { onRead: line => root._stderr = (root._stderr + "\n" + line).slice(-600) }
        onStarted: {
            root._ready = true;
            root._pump();
        }
        onExited: code => {
            root._ready = false;
            root._waitFor = "";
            root.question = null;
            root._row = -1;
            root._queue = [];
            if (root._stopping) { root.phase = "off"; return; }
            root.phase = "error";
            root._add("error", "pi stopped (exit " + code + ")" + root._stderr);
        }
    }

    Process {
        id: sessionsProc
        command: [root.agentDir + "/sessions.sh"]
        stdout: StdioCollector {
            onStreamFinished: root.sessions = this.text.split("\n").filter(l => l !== "").map(l => JSON.parse(l))
        }
    }

    Timer {
        interval: 15 * 60 * 1000
        running: proc.running && !root.busy && !root.panelOpen
        onTriggered: root.stop()
    }

    onPanelOpenChanged: {
        if (!root.panelOpen) return;
        root.checkInstalled();
        root.start();
        root.refreshSessions();
    }

    // ── One-click install (docs/APPS.md) ──
    property bool installed: true   // optimistic: no install flash at startup
    readonly property bool installing: installProc.running
    readonly property var installCheckCommand:
        [Paths.dotsDir + "/packages/apps/install/homechat/install.sh", "--check"]

    function checkInstalled() {
        if (!installCheck.running) installCheck.running = true;
    }

    function install() {
        if (installProc.running) return;
        installProc.command = Apps.floatingTerminalCommand(
            Paths.dotsCli + " install apps --only homechat");
        installProc.running = true;
        PanelService.close("homechat");   // the overlay would cover the terminal
    }

    Process {
        id: installCheck
        running: true
        command: root.installCheckCommand
        onExited: code => {
            root.installed = code === 0;
            if (!root.installed) root.stop();
        }
    }

    Process {
        id: installProc
        onExited: postInstallCheck.running = true
    }

    // No Quickshell.reload (docs/APPS.md): the app adds no QML modules
    Process {
        id: postInstallCheck
        command: root.installCheckCommand
        onExited: code => {
            root.installed = code === 0;
            if (root.installed) PanelService.open("homechat");
        }
    }

    IpcHandler {
        target: "homechatctl"

        function status(): string {
            return root.phase + " installed=" + root.installed + " running=" + proc.running + " rows=" + root.messages.count
                + " question=" + (root.question !== null) + " session=" + root.sessionFile;
        }
    }
}
