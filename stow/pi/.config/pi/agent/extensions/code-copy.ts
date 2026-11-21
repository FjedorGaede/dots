// Copy code blocks from the last answer exactly as written — no indent,
// no terminal line wrapping. Rendering stays untouched; only public API.
//   alt+1 … alt+9   copy block N of the last answer
//   alt+c / /cc [N] picker (or block N); single block is copied directly
import { spawn } from "node:child_process";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

type Block = { lang: string; code: string };

/** Fenced blocks (``` or ~~~, any length ≥ 3) from markdown source. */
function extractBlocks(text: string): Block[] {
	const blocks: Block[] = [];
	const lines = text.split("\n");
	for (let i = 0; i < lines.length; i++) {
		const open = lines[i].match(/^\s{0,3}(`{3,}|~{3,})\s*([^\s`]*)/);
		if (!open) continue;
		const fence = open[1];
		const body: string[] = [];
		let j = i + 1;
		for (; j < lines.length; j++) {
			const l = lines[j].trimStart();
			if (l.startsWith(fence[0].repeat(fence.length)) && l.replace(/[`~]/g, "").trim() === "") break;
			body.push(lines[j]);
		}
		blocks.push({ lang: open[2] ?? "", code: body.join("\n") });
		i = j;
	}
	return blocks;
}

/** Text of the newest assistant message on the current branch. */
function lastAnswer(ctx: ExtensionContext): string {
	const branch = ctx.sessionManager.getBranch() as any[];
	for (let i = branch.length - 1; i >= 0; i--) {
		const m = branch[i]?.message;
		if (branch[i]?.type === "message" && m?.role === "assistant" && Array.isArray(m.content)) {
			const text = m.content.filter((p: any) => p?.type === "text").map((p: any) => p.text ?? "").join("\n");
			if (text.trim()) return text;
		}
	}
	return "";
}

/** wl-copy with explicit text type (plain wl-copy may guess e.g. application/x-ruby). */
function wlCopy(text: string): Promise<boolean> {
	return new Promise((resolve) => {
		let done = false;
		const finish = (ok: boolean) => { if (!done) { done = true; resolve(ok); } };
		try {
			const child = spawn("wl-copy", ["--type", "text/plain;charset=utf-8"], { stdio: ["pipe", "ignore", "ignore"] });
			child.on("error", () => finish(false));
			child.on("exit", (code) => finish(code === 0));
			child.stdin.on("error", () => finish(false));
			child.stdin.end(text);
			setTimeout(() => finish(false), 3000).unref();
		} catch {
			finish(false);
		}
	});
}

async function copy(block: Block | undefined, total: number, ctx: ExtensionContext) {
	if (!block) {
		ctx.ui.notify(total ? `Last answer has only ${total} code block(s)` : "Last answer has no code blocks", "warning");
		return;
	}
	if (!(await wlCopy(block.code))) {
		// Fallback: let the terminal set the clipboard (OSC 52).
		process.stdout.write(`\x1b]52;c;${Buffer.from(block.code).toString("base64")}\x07`);
	}
	const first = block.code.split("\n")[0].slice(0, 50);
	ctx.ui.notify(`Copied: ${first}${block.code.includes("\n") ? " …" : ""}`, "info");
}

async function pick(ctx: ExtensionContext, n?: number) {
	const blocks = extractBlocks(lastAnswer(ctx));
	if (n !== undefined) return copy(blocks[n - 1], blocks.length, ctx);
	if (blocks.length <= 1) return copy(blocks[0], blocks.length, ctx);
	const labels = blocks.map((b, i) => `${i + 1}. ${b.lang || "code"} · ${b.code.split("\n")[0].slice(0, 60)}`);
	const choice = await ctx.ui.select("Copy which code block?", labels);
	if (choice) await copy(blocks[labels.indexOf(choice)], blocks.length, ctx);
}

export default function codeCopy(pi: ExtensionAPI) {
	for (let n = 1; n <= 9; n++) {
		pi.registerShortcut(`alt+${n}` as any, {
			description: `Copy code block ${n} of the last answer`,
			handler: (ctx) => pick(ctx, n),
		});
	}
	pi.registerShortcut("alt+c" as any, {
		description: "Copy a code block of the last answer",
		handler: (ctx) => pick(ctx),
	});
	pi.registerCommand("cc", {
		description: "Copy a code block of the last answer: /cc [N]",
		handler: async (args, ctx) => {
			const n = Number.parseInt(args.trim(), 10);
			return pick(ctx, Number.isInteger(n) ? n : undefined);
		},
	});
}
