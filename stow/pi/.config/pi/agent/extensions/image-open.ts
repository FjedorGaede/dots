// Open images mentioned in the chat.
//   /img   pick from all images of this session, newest first
//          (a single image opens directly)
// PNG/JPEG open in satty: draw, Enter copies the result and closes, then
// ctrl+v pastes it into pi. Formats satty isn't made for open in swayimg.
import { spawn } from "node:child_process";
import { statSync } from "node:fs";
import { homedir } from "node:os";
import { resolve } from "node:path";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

const MAX_IMAGES = 30;
const EXT = "(?:png|jpe?g|webp|gif|bmp|avif|svg)";
// Quoted, backticked or (markdown link) paths may contain spaces, bare ones not.
const DELIMITED = new RegExp(`(["'\`])([^"'\`\\n]+\\.${EXT})\\1|\\(([^()\\n]+\\.${EXT})\\)`, "gi");
const BARE = new RegExp(`[^\\s"'\`()<>\\[\\]|:,;=*]+\\.${EXT}(?![\\w-])`, "gi");

/** Every string inside a message part (text, tool arguments, …) except image data. */
function strings(value: unknown, out: string[] = []): string[] {
	if (typeof value === "string") out.push(value);
	else if (Array.isArray(value)) for (const v of value) strings(v, out);
	else if (value && typeof value === "object" && (value as any).type !== "image") {
		for (const v of Object.values(value)) strings(v, out);
	}
	return out;
}

function toFile(raw: string, cwd: string): string | undefined {
	let path = raw.trim().replace(/^file:\/\//, "");
	if (path.startsWith("~/")) path = homedir() + path.slice(1);
	const candidates = [path];
	try { candidates.push(decodeURIComponent(path)); } catch { /* not URL-encoded */ }
	for (const c of candidates) {
		const file = resolve(cwd, c);
		try { if (statSync(file).isFile()) return file; } catch { /* does not exist */ }
	}
	return undefined;
}

/** Existing image files mentioned in the current branch, newest first. */
export function findImages(branch: any[], cwd: string): string[] {
	const found = new Set<string>();
	for (let i = branch.length - 1; i >= 0; i--) {
		if (branch[i]?.type !== "message") continue;
		for (const text of strings(branch[i].message?.content).reverse()) {
			const hits = [
				...[...text.matchAll(DELIMITED)].map((m) => ({ at: m.index, raw: m[2] ?? m[3] })),
				...[...text.matchAll(BARE)].map((m) => ({ at: m.index, raw: m[0] })),
			].sort((a, b) => b.at - a.at);
			for (const { raw } of hits) {
				const file = toFile(raw, cwd);
				if (file) found.add(file);
				if (found.size >= MAX_IMAGES) return [...found];
			}
		}
	}
	return [...found];
}

function open(file: string, ctx: ExtensionContext) {
	const [cmd, args] = /\.(png|jpe?g)$/i.test(file)
		// Same options as the screenshot script (hypr/scripts/screenshot.sh)
		? ["satty", ["--filename", file, "--copy-command", "wl-copy --type image/png",
			"--actions-on-enter", "save-to-clipboard", "--early-exit"]] as const
		: ["swayimg", [file]] as const;
	const child = spawn(cmd, args, { detached: true, stdio: "ignore" });
	child.on("error", (e) => ctx.ui.notify(`Could not start ${cmd}: ${e.message}`, "error"));
	child.unref();
}

export default function imageOpen(pi: ExtensionAPI) {
	pi.registerCommand("img", {
		description: "Open an image from this session",
		handler: async (_args, ctx) => {
			const images = findImages(ctx.sessionManager.getBranch() as any[], ctx.cwd);
			if (images.length === 0) return ctx.ui.notify("No images in this session", "warning");
			if (images.length === 1) return open(images[0], ctx);
			const home = homedir();
			const labels = images.map((f) => (f.startsWith(`${home}/`) ? `~${f.slice(home.length)}` : f));
			const choice = await ctx.ui.select("Open which image?", labels);
			if (choice) open(images[labels.indexOf(choice)], ctx);
		},
	});
}
