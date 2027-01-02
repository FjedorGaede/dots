# Thoughts

Talk as long as you like (brain dump, website feedback), get a transcript
afterwards. Unlike dictation (F9) nothing is held down, nothing is pasted, and
there is no silence timeout or clip limit.

## Parts

| File | Role |
|---|---|
| `services/ThoughtsService.qml` | State, processes, notifications, IPC `thoughts` |
| `thoughts.py` | `record` / `process` / `list` (details in its docstring) |
| `ThoughtsIndicator.qml` | Bar widget: bubbling bars, time, pause, stop, discard (second click confirms); dots while transcribing |

Wiring outside this folder: `modules/bar/AppStatusArea.qml` (widget),
`HomeMenu.qml` (tile), `modules/overlays/Transcripts.qml` (history, filter
"Thoughts"), `config/Paths.qml` (`thoughts`), `services/IdleService.qml` (no
idle suspend while recording), `hypr/keybinds.lua` (Super+F9).

## Flow

`idle` → Super+F9 / home tile → `recording` ⇄ `paused` → stop → transcribing →
notification (Copy / Show folder).

Transcribing: cut pauses ≥ 0.8 s (threshold adapts to the microphone) → chunks
of up to 60 s, cut in pauses → whispy's speech server (`[stt]` in
`whispy/config.toml`) → `corrections` + fuzzy glossary, as in dictation. A pause
≥ 3 s becomes a new paragraph.

```
qs ipc call thoughts toggle | pause | discard | retry | status
```

## Storage

`~/.local/share/thoughts/<yyyy-MM-dd_HH-mm-ss>/`

- `transcript.md` — the text; edit or delete it freely, the history reads the files
- `audio.opus` — the recording without the silence
- `raw.pcm` — only until the transcript exists. Still there = failed or
  interrupted → retried after the next recording, at shell start, or with `retry`

Separate from whispy's `transcripts.jsonl`: whispy owns and rotates that file.

## Install

`packages/apps/install/thoughts/install.sh` (`--check`); needs the dictation app.
Not installed → Super+F9 / the tile runs the install.
