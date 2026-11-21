// Agent team via herdr: spawn a pi agent in its own named tab, message it,
// read it, close it. The child can message back to its parent the same way.
// Needs to run inside herdr (HERDR_ENV=1). See `herdr --skill` for the CLI.
// Messages go through a file inbox per pane (not typed into the terminal), so
// they never mix with what the user is typing. They trigger no turn: they are
// attached silently to the user's next prompt.
import { appendFileSync, existsSync, mkdirSync, readFileSync, renameSync, unlinkSync, watch, writeFileSync, type FSWatcher } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

const text = (t: string, isError = false) => ({ content: [{ type: "text" as const, text: t }], details: {}, isError });

export default function herdrTeam(pi: ExtensionAPI) {
	if (process.env.HERDR_ENV !== "1") return;
	const self = process.env.HERDR_PANE_ID ?? "";
	const parent = process.env.PI_PARENT_AGENT; // set for spawned children
	const spawned = new Set<string>(); // names this session created; only these may be closed

	const INBOX = join(homedir(), ".cache/pi-herdr/inbox");
	const inboxFile = (pane: string) => join(INBOX, `${pane.replace(/[^\w-]/g, "_")}.jsonl`);
	const TASKS = join(homedir(), ".cache/pi-herdr/tasks");
	mkdirSync(INBOX, { recursive: true });
	mkdirSync(TASKS, { recursive: true });
	const mine = inboxFile(self);
	function drain() {
		if (!existsSync(mine)) return;
		const tmp = `${mine}.${process.pid}.reading`;
		try { renameSync(mine, tmp); } catch { return; }
		const lines = readFileSync(tmp, "utf8").split("\n").filter(Boolean);
		unlinkSync(tmp);
		for (const l of lines) {
			try {
				const m = JSON.parse(l);
				const msg = `[message from agent ${m.from}] ${m.text}`;
				// Act now if this is a spawned child, or the main agent is idle and the user isn't typing.
				// Otherwise attach silently to the user's next prompt so we never interrupt them.
				const userTyping = !!ctx?.ui.getEditorText().trim();
				if (parent || (ctx?.isIdle() && !userTyping)) pi.sendUserMessage(msg, { deliverAs: "followUp" });
				else pi.sendMessage({ customType: "agent-message", content: msg, display: false }, { deliverAs: "nextTurn" });
			} catch { /* skip broken line */ }
		}
	}
	let watcher: FSWatcher | undefined;
	let ctx: ExtensionContext | undefined;
	pi.on("session_start", (_e, c) => {
		ctx = c;
		watcher?.close();
		watcher = watch(INBOX, (_e, f) => { if (f && join(INBOX, f) === mine) drain(); });
		drain();
	});
	pi.on("session_shutdown", () => { watcher?.close(); watcher = undefined; });

	async function herdr(args: string[]) {
		const r = await pi.exec("herdr", args, { timeout: 330_000 });
		if (r.code !== 0) throw new Error((r.stderr || r.stdout).trim());
		return r.stdout.trim() ? JSON.parse(r.stdout) : {};
	}
	const run = async (fn: () => Promise<string>) => {
		try { return text(await fn()); } catch (e) { return text(String(e instanceof Error ? e.message : e), true); }
	};

	const STOP = new Set("der die das ein eine einen und oder mal bitte kurz check pruef pruefe schau schaue guck nach ob ist es wir ich du mir mich für mit von zu im in den dem the a an and or to of for please check look if is".split(" "));
	async function autoName(task: string) {
		const words = task.toLowerCase().replace(/ä/g, "ae").replace(/ö/g, "oe").replace(/ü/g, "ue").replace(/ß/g, "ss")
			.normalize("NFKD").replace(/[̀-ͯ]/g, "").replace(/[^a-z0-9\s-]/g, " ").split(/\s+/)
			.filter((w) => w.length > 2 && !STOP.has(w));
		const base = (words.slice(0, 2).join("-") || "agent").replace(/^[^a-z]+/, "").slice(0, 24) || "agent";
		const live = new Set<string>(((await herdr(["agent", "list"])).result?.agents ?? []).map((a: any) => a.name).filter(Boolean));
		let name = base, i = 2;
		while (live.has(name)) name = `${base}-${i++}`;
		return name;
	}

	async function spawn(task: string, cwd: string, name?: string) {
		name = name || await autoName(task);
		const tab = await herdr(["tab", "create", "--label", name, "--cwd", cwd, "--no-focus",
			"--workspace", process.env.HERDR_WORKSPACE_ID ?? "", "--env", `PI_PARENT_AGENT=${self}`, "--env", `PI_AGENT_NAME=${name}`]);
		const pane = tab.result.root_pane.pane_id;
		// Task is passed as pi's initial-prompt argument, so nothing is typed into the editor.
		const prompt = `${task}\n\n(You were spawned by another pi agent. When done or blocked, report back with the message_agent tool to target "${self}". Keep the report short.)`;
		// herdr refuses multi-line/quoted shell args, so hand the task over as an @file.
		const taskFile = join(TASKS, `${name}-${Date.now()}.md`);
		writeFileSync(taskFile, prompt);
		await herdr(["agent", "start", name, "--kind", "pi", "--pane", pane, "--timeout", "60000", "--", `@${taskFile}`]);
		spawned.add(name);
		return `Spawned "${name}" in tab ${tab.result.tab.tab_id}. It will report back via message.`;
	}

	pi.registerCommand("delegate", {
		description: "Send a task to a new pi agent in its own herdr tab (name is picked automatically)",
		handler: async (args, ctx) => {
			const task = args.trim();
			if (!task) return ctx.ui.notify("Usage: /delegate <task>", "warning");
			ctx.ui.notify("Delegating…", "info");
			try { ctx.ui.notify(await spawn(task, ctx.cwd), "info"); }
			catch (e) { ctx.ui.notify(`delegate failed: ${e instanceof Error ? e.message : e}`, "error"); }
		},
	});

	pi.registerTool({
		name: "spawn_agent",
		label: "Spawn Agent",
		description: "Start a new pi agent in its own herdr tab and give it a task. Use only when the user asks to delegate / send off another agent. Returns immediately; the child reports back via message_agent.",
		parameters: Type.Object({
			task: Type.String({ description: "Self-contained task for the child agent" }),
			name: Type.Optional(Type.String({ description: "Optional short name [a-z][a-z0-9_-]{0,31}; auto-picked if omitted" })),
			cwd: Type.Optional(Type.String({ description: "Working directory (default: current)" })),
		}),
		execute: (_id, p, _signal, _onUpdate, ctx) => run(() => spawn(p.task, p.cwd ?? ctx.cwd, p.name)),
	});

	pi.registerTool({
		name: "message_agent",
		label: "Message Agent",
		description: `Send a message to another pi agent in herdr (by name or pane id).${parent ? ` Your parent agent is "${parent}" — report results there.` : ""}`,
		parameters: Type.Object({
			target: Type.String({ description: "Agent name or pane id" }),
			message: Type.String(),
		}),
		execute: (_id, p) => run(async () => {
			const a = await herdr(["agent", "get", p.target]);
			const pane = a.result?.agent?.pane_id;
			if (!pane) throw new Error(`Agent "${p.target}" not found.`);
			const from = process.env.PI_AGENT_NAME ? `"${process.env.PI_AGENT_NAME}" (${self})` : `main (${self})`;
			appendFileSync(inboxFile(pane), JSON.stringify({ from, text: p.message, at: Date.now() }) + "\n");
			return `Sent to ${p.target}.`;
		}),
	});

	pi.registerTool({
		name: "read_agent",
		label: "Read Agent",
		description: "Read recent terminal output and status of another agent. Use sparingly; prefer waiting for its message.",
		parameters: Type.Object({
			target: Type.String(),
			lines: Type.Optional(Type.Number({ description: "Default 60" })),
		}),
		execute: (_id, p) => run(async () => {
			const r = await pi.exec("herdr", ["agent", "read", p.target, "--source", "recent-unwrapped", "--lines", String(p.lines ?? 60)]);
			if (r.code !== 0) throw new Error(r.stderr.trim());
			return r.stdout;
		}),
	});

	pi.registerTool({
		name: "close_agent",
		label: "Close Agent",
		description: "Close the tab of an agent this session spawned. Only on the user's request or when the child reported it is done and the user agreed.",
		parameters: Type.Object({ name: Type.String() }),
		execute: (_id, p) => run(async () => {
			if (!spawned.has(p.name)) throw new Error(`"${p.name}" was not spawned by this session; not closing.`);
			const a = await herdr(["agent", "get", p.name]);
			const tabId = a.result?.agent?.tab_id ?? a.result?.tab_id;
			if (!tabId) throw new Error(`No tab found for "${p.name}".`);
			await herdr(["tab", "close", tabId]);
			spawned.delete(p.name);
			return `Closed ${p.name} (${tabId}).`;
		}),
	});
}
