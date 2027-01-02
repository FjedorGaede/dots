pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

import qs.config

// Thoughts: talk as long as you like, get a transcript afterwards (overview:
// modules/thoughts/README.md). thoughts.py records, cuts the silence and
// transcribes with whispy's local speech model; this service drives it.
//
//   qs ipc call thoughts toggle | pause | discard | retry | status
//
// Recording and transcribing are separate processes: a new recording can
// start while the last one is still being transcribed.
Singleton {
    id: root

    property string phase: "idle"        // "idle" | "recording" | "paused"
    readonly property bool active: root.phase !== "idle"
    readonly property bool transcribing: processProc.running

    property real elapsed: 0             // seconds, paused time excluded
    property real level: 0               // loudness 0..1

    readonly property string script: Quickshell.shellPath("modules/thoughts/thoughts.py")
    readonly property int sigint: 2
    readonly property int sigusr1: 10
    readonly property int sigusr2: 12

    function toggle() {
        if (root.active) root.stop();
        else root.start();
    }

    function start() {
        if (recProc.running) return;
        if (!root.installed) {
            root.install();
            return;
        }
        root.elapsed = 0;
        root.level = 0;
        recProc.discarded = false;
        recProc.command = ["python3", root.script, "record",
            Paths.thoughts + "/" + Qt.formatDateTime(new Date(), "yyyy-MM-dd_HH-mm-ss")];
        root.phase = "recording";
        recProc.running = true;
    }

    function stop() {
        if (root.active) recProc.signal(root.sigint);
    }

    function togglePause() {
        if (!root.active) return;
        recProc.signal(root.sigusr2);
        root.level = 0;
        root.phase = root.phase === "paused" ? "recording" : "paused";
    }

    // Deletes the running recording — callers ask for confirmation
    function discard() {
        if (!root.active) return;
        recProc.discarded = true;
        recProc.signal(root.sigusr1);
    }

    // Transcribes everything that isn't yet, incl. earlier failures
    function processPending() {
        if (processProc.running) processProc.again = true;
        else processProc.running = true;
    }

    function formatElapsed(secs) {
        const s = Math.floor(secs), h = Math.floor(s / 3600);
        const pad = n => (n < 10 ? "0" : "") + n;
        return (h > 0 ? h + ":" : "") + pad(Math.floor(s / 60) % 60) + ":" + pad(s % 60);
    }

    Process {
        id: recProc
        property bool discarded: false
        stdout: SplitParser {
            // "<seconds> <level>"
            onRead: line => {
                if (root.phase !== "recording") return;
                const f = line.split(" ");
                root.elapsed = Number(f[0]) || 0;
                root.level = Number(f[1]) || 0;
            }
        }
        stderr: StdioCollector { id: recErr }
        onExited: code => {
            root.phase = "idle";
            root.level = 0;
            if (code !== 0)
                Apps.notify("Thought recording stopped", recErr.text.trim().split("\n").pop()
                    || ("recorder exited with " + code));
            if (!recProc.discarded) root.processPending();
        }
    }

    Process {
        id: processProc
        property bool again: false       // another recording ended meanwhile
        command: ["python3", root.script, "process", Paths.thoughts]
        stdout: SplitParser {
            onRead: line => {
                let r;
                try { r = JSON.parse(line); } catch (e) { return; }
                root.report(r);
            }
        }
        stderr: SplitParser { onRead: line => console.info("thoughts: " + line) }
        onExited: {
            if (!processProc.again) return;
            processProc.again = false;
            Qt.callLater(root.processPending);
        }
    }

    function report(r) {
        if (r.error) {
            Apps.notify("Transcription failed", r.error + "\nThe recording is kept and retried next time.");
            return;
        }
        if (!r.text) {
            Apps.notify("No speech recognized", "The audio is in " + r.dir);
            return;
        }
        const preview = r.text.length > 140 ? r.text.slice(0, 140) + "…" : r.text;
        // notify-send blocks until an action is chosen → detached shell
        Quickshell.execDetached(["sh", "-c",
            'a=$(notify-send -a Thoughts -A copy=Copy -A folder="Show folder" -- "Thought transcribed" "$1") || exit 0; '
            + 'case "$a" in copy) wl-copy < "$2/transcript.md" ;; folder) xdg-open "$2" ;; esac',
            "sh", preview, r.dir]);
    }

    // Left over from a shell restart or a failed run. Delayed: at login the
    // speech model needs a moment to load
    Timer {
        running: true
        interval: 10000
        onTriggered: root.processPending()
    }

    // ── Install (docs/APPS.md) ──
    property bool installed: true        // optimistic, as in RecorderService
    readonly property var installCheckCommand:
        [Paths.dotsDir + "/packages/apps/install/thoughts/install.sh", "--check"]

    function install() {
        if (installProc.running) return;
        installProc.command = Apps.floatingTerminalCommand(
            Paths.dotsCli + " install apps --only thoughts");
        installProc.running = true;
    }

    Process {
        id: installCheck
        running: true
        command: root.installCheckCommand
        onExited: code => root.installed = code === 0
    }

    Process {
        id: installProc
        onExited: installCheck.running = true
    }

    IpcHandler {
        target: "thoughts"

        function toggle(): void { root.toggle() }
        function pause(): void { root.togglePause() }
        function discard(): void { root.discard() }
        function retry(): void { root.processPending() }
        function status(): string {
            return root.phase + " elapsed=" + Math.floor(root.elapsed)
                + " transcribing=" + root.transcribing + " installed=" + root.installed;
        }
    }
}
