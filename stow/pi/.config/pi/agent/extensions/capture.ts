// /friction and /pi-todo: dump a note to a file without involving the model.
// Nothing is sent to the LLM and nothing enters the session context.
// Logs live next to the retro skill (inside ~/dots via the skills symlink).
import { appendFile, mkdir } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

const LOG_DIR = join(homedir(), ".config/pi/agent/skills/retro/log");

async function capture(file: string, label: string, args: string, ctx: ExtensionContext) {
	const text = args.trim();
	if (!text) {
		ctx.ui.notify(`Usage: /${label} <text>`, "warning");
		return;
	}
	const sm = ctx.sessionManager;
	const ts = new Date().toISOString().slice(0, 16).replace("T", " ");
	const entry =
		`- [ ] ${ts} — ${text.replace(/\n+/g, " ")}\n` +
		`  - cwd: ${ctx.cwd}\n` +
		`  - session: ${sm.getSessionFile() ?? "(none)"} @ entry ${sm.getLeafId() ?? "-"}\n`;
	await mkdir(LOG_DIR, { recursive: true });
	await appendFile(join(LOG_DIR, file), entry, "utf8");
	ctx.ui.notify(`${label} noted.`, "info");
}

export default function captureExtension(pi: ExtensionAPI) {
	pi.registerCommand("friction", {
		description: "Log something that annoyed you (not sent to the model)",
		handler: (args, ctx) => capture("friction.md", "friction", args, ctx),
	});
	pi.registerCommand("pi-todo", {
		description: "Log an idea for improving pi (not sent to the model)",
		handler: (args, ctx) => capture("pi-todo.md", "pi-todo", args, ctx),
	});
}
