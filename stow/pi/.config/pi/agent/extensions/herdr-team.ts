// Agent team via herdr: spawn a pi agent in its own named tab, message it,
// read it, close it. The child can message back to its parent the same way.
// Needs to run inside herdr (HERDR_ENV=1). See `herdr --skill` for the CLI.
// Messages go through a file inbox per pane (not typed into the terminal), so
// they never mix with what the user is typing. They trigger no turn: they are
// attached silently to the user's next prompt.
import { appendFileSync, existsSync, mkdirSync, readFileSync, renameSync, unlinkSync, watch, writeFileSync, type FSWatcher } from "node:fs";
import { createConnection } from "node:net";
import { homedir } from "node:os";
import { join } from "node:path";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

const text = (t: string, isError = false) => ({ content: [{ type: "text" as const, text: t }], details: {}, isError });

export default function herdrTeam(pi: ExtensionAPI) {
	// Registered before the herdr check so `pi --orchestrator` never fails as an unknown flag.
	pi.registerFlag("orchestrator", { description: "Start as orchestrator: delegate work to agents in own worktrees", type: "boolean", default: false });
	if (process.env.HERDR_ENV !== "1") return;
	const self = process.env.HERDR_PANE_ID ?? "";
	// Set for spawned children. The env only lasts until herdr restarts (it restores panes and
	// sessions without it), so a child also keeps it in a file per pane. cwd guards against a
	// reused pane id.
	const PARENTS = join(homedir(), ".cache/pi-herdr/parents");
	const parentFile = join(PARENTS, `${self.replace(/[^\w-]/g, "_")}.json`);
	const origin = loadOrigin();
	const { parent, name: selfName } = origin;
	function loadOrigin(): { parent?: string; key?: string; name?: string } {
		const { PI_PARENT_AGENT: parent, PI_PARENT_TREE_KEY: key, PI_AGENT_NAME: name } = process.env;
		if (parent) {
			try {
				mkdirSync(PARENTS, { recursive: true });
				writeFileSync(parentFile, JSON.stringify({ parent, key, name, cwd: process.cwd() }));
			} catch { /* only costs the tree after a restart */ }
			return { parent, key, name };
		}
		try {
			const saved = JSON.parse(readFileSync(parentFile, "utf8"));
			if (saved.cwd === process.cwd()) return saved;
		} catch { /* not a spawned agent */ }
		return {};
	}
	// Names this session created; only these may be closed. workspace is set for worktree agents.
	const spawned = new Map<string, { tab?: string; workspace?: string; path?: string }>();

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

	// ---- Agent tree in herdr's sidebar. Each agent reports $tree (branch glyph, rendered by
	// [ui.sidebar.agents] in herdr's config.toml) and $tree_key (path of padded pane ids), and the
	// panel is sorted by that key, so children land right below their parent across workspaces.
	const padId = (pane: string) => pane.split(":").map((s) => s.padStart(6, "0")).join(":");
	const parentKey = origin.key || (parent ? padId(parent) : "");
	const treeKey = parentKey ? `${parentKey}/${padId(self)}` : padId(self);
	async function reportTree() {
		if (!self) return;
		const depth = treeKey.split("/").length - 1;
		// herdr trims leading spaces in tokens, so deeper levels get a longer branch instead.
		const tree = depth ? ["--token", `tree=└${"─".repeat(depth * 2 - 1)}`] : ["--clear-token", "tree"];
		await pi.exec("herdr", ["pane", "report-metadata", self, "--source", "pi-team", "--token", `tree_key=${treeKey}`, ...tree], { timeout: 5000 });
		// agent.view.set has no CLI command. It is lost on a herdr server restart, so every session sets it again.
		if (!process.env.HERDR_SOCKET_PATH) return;
		const sock = createConnection(process.env.HERDR_SOCKET_PATH);
		sock.setTimeout(2000, () => sock.destroy());
		sock.on("error", () => {});
		sock.on("data", () => sock.destroy());
		sock.on("connect", () => sock.write(JSON.stringify({ id: "pi-team:view", method: "agent.view.set", params: {
			source: "pi-team", label: "tree",
			sort: [{ field: { token: "tree_key" } }, { field: "workspace_order" }, { field: "tab_order" }, { field: "pane_order" }],
		} }) + "\n"));
	}

	let watcher: FSWatcher | undefined;
	let ctx: ExtensionContext | undefined;
	pi.on("session_start", (_e, c) => {
		ctx = c;
		restoreMode(c);
		void reportTree().catch(() => {});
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
	// Human-readable place of a pane: workspace + tab labels, never raw ids like wJ:p2.
	async function where(pane: string) {
		try {
			const p = (await herdr(["pane", "get", pane])).result.pane;
			const ws = ((await herdr(["workspace", "list"])).result.workspaces ?? []).find((w: any) => w.workspace_id === p.workspace_id);
			const tab = ((await herdr(["tab", "list"])).result.tabs ?? []).find((t: any) => t.tab_id === p.tab_id);
			return `workspace "${ws?.label ?? "?"}", tab "${tab?.label ?? "?"}"`;
		} catch { return "unknown place"; }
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

	async function isGitRepo(cwd: string) {
		const r = await pi.exec("git", ["-C", cwd, "rev-parse", "--is-inside-work-tree"]);
		return r.code === 0 && r.stdout.trim() === "true";
	}

	async function spawn(task: string, cwd: string, name?: string, worktree?: boolean, model?: string) {
		name = name || await autoName(task);
		const m = model?.trim();
		if (m && /\s/.test(m)) throw new Error(`Invalid model "${m}": must not contain whitespace.`);
		const env = ["--env", `PI_PARENT_AGENT=${self}`, "--env", `PI_AGENT_NAME=${name}`, "--env", `PI_PARENT_TREE_KEY=${treeKey}`];
		let pane: string, place: string, note = "";
		if (worktree ?? (orchestrator && await isGitRepo(cwd))) {
			// Own git worktree + herdr workspace on branch pi/<name>. worktree create can't set env,
			// so open a tab with env in the new workspace and drop the empty root tab.
			const wt = await herdr(["worktree", "create", "--cwd", cwd, "--branch", `pi/${name}`, "--label", name, "--no-focus"]);
			const ws = wt.result.workspace.workspace_id, path = wt.result.worktree.path;
			const tab = await herdr(["tab", "create", "--workspace", ws, "--label", name, "--cwd", path, "--no-focus", ...env]);
			await herdr(["tab", "close", wt.result.tab.tab_id]).catch(() => {});
			pane = tab.result.root_pane.pane_id;
			spawned.set(name, { workspace: ws, path });
			place = `workspace "${name}", worktree ${path} (branch pi/${name})`;
			note = ` You work in your own git worktree ${path} on branch pi/${name}. Stay inside it. Do not merge or push.`;
		} else {
			const tab = await herdr(["tab", "create", "--label", name, "--cwd", cwd, "--no-focus",
				"--workspace", process.env.HERDR_WORKSPACE_ID ?? "", ...env]);
			pane = tab.result.root_pane.pane_id;
			spawned.set(name, { tab: tab.result.tab.tab_id });
			place = `tab "${name}"`;
		}
		// Task is passed as pi's initial-prompt argument, so nothing is typed into the editor.
		const prompt = `${task}\n\n(You were spawned by another pi agent.${note} When done or blocked, report back with the message_agent tool; leave target empty, it goes to your parent. Keep the report short. Never mention pane/tab/workspace ids like wJ:p2; use agent, workspace and tab names.)`;
		// herdr refuses multi-line/quoted shell args, so hand the task over as an @file.
		const taskFile = join(TASKS, `${name}-${Date.now()}.md`);
		writeFileSync(taskFile, prompt);
		await herdr(["agent", "start", name, "--kind", "pi", "--pane", pane, "--timeout", "60000", "--", ...(m ? ["--model", m] : []), `@${taskFile}`]);
		return `Spawned "${name}" in ${place}${m ? ` (${m})` : ""}. It will report back via message.`;
	}

	// ---- Orchestrator mode: role prompt every turn, no edit/write. Survives compaction and resume.
	const ROLE = join(homedir(), ".config/pi/agent/roles/orchestrator.md");
	let orchestrator = false;
	function setMode(on: boolean, c?: ExtensionContext) {
		orchestrator = on;
		c?.ui.setStatus("orchestrator", on && c ? c.ui.theme.fg("accent", "● orchestrator") : undefined);
	}
	function restoreMode(c: ExtensionContext) {
		let on = pi.getFlag("orchestrator") === true;
		for (const e of c.sessionManager.getBranch() as any[])
			if (e.type === "custom" && e.customType === "orchestrator-mode") on = !!e.data?.on;
		setMode(on, c);
	}
	pi.on("session_tree", (_e, c) => restoreMode(c));
	pi.registerCommand("orchestrator", {
		description: "Toggle orchestrator mode (delegate everything to agents in own worktrees)",
		handler: async (_args, c) => {
			setMode(!orchestrator, c);
			pi.appendEntry("orchestrator-mode", { on: orchestrator });
			c.ui.notify(`Orchestrator mode ${orchestrator ? "on" : "off"}`, "info");
		},
	});
	pi.on("before_agent_start", (e) => {
		if (!orchestrator) return;
		const role = existsSync(ROLE) ? readFileSync(ROLE, "utf8") : "You are an orchestrator. Delegate all work with spawn_agent; do not edit files.";
		e.systemPromptOptions.sections["orchestrator-role"] = role;
	});
	pi.on("tool_call", (e) => {
		if (orchestrator && (e.toolName === "edit" || e.toolName === "write"))
			return { block: true, reason: "Orchestrator mode: do not edit files yourself. Delegate with spawn_agent." };
	});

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
		description: "Start a new pi agent and give it a task. Default: own herdr tab; in orchestrator mode inside a git repo: own worktree + workspace (branch pi/<name>). Use only when the user asks to delegate, or in orchestrator mode. Returns immediately; the child reports back via message_agent.",
		parameters: Type.Object({
			task: Type.String({ description: "Self-contained task for the child agent" }),
			name: Type.Optional(Type.String({ description: "Optional short name [a-z][a-z0-9_-]{0,31}; auto-picked if omitted" })),
			cwd: Type.Optional(Type.String({ description: "Working directory (default: current)" })),
			worktree: Type.Optional(Type.Boolean({ description: "Own git worktree + workspace. Default: on in orchestrator mode inside a git repo" })),
			model: Type.Optional(Type.String({ description: "Optional model override in provider/id[:thinking] format (e.g. antigravity/gemini-4-neon). Omit for default." })),
		}),
		execute: (_id, p, _signal, _onUpdate, ctx) => run(() => spawn(p.task, p.cwd ?? ctx.cwd, p.name, p.worktree, p.model)),
	});

	pi.registerTool({
		name: "provider_usage",
		label: "Provider Usage",
		description: "Check current AI provider usage/limits (Anthropic, Antigravity/Gemini, OpenRouter) and configured models. Call before spawning agents to decide whether to use another provider.",
		parameters: Type.Object({}),
		execute: () => run(async () => {
			const script = join(homedir(), ".config/quickshell/scripts/ai-usage.py");
			const r = await pi.exec("python3", ["-I", script], { timeout: 20_000 });
			if (r.code !== 0) throw new Error((r.stderr || r.stdout).trim() || "ai-usage.py failed");
			const usage = JSON.parse(r.stdout);
			let settings: any = {};
			try { settings = JSON.parse(readFileSync(join(homedir(), ".config/pi/agent/settings.json"), "utf8")); } catch { /* ignore */ }
			const defaultModel = settings.defaultProvider && settings.defaultModel
				? `${settings.defaultProvider}/${settings.defaultModel}`
				: settings.defaultModel ?? null;
			return JSON.stringify({ defaultModel, enabledModels: settings.enabledModels ?? [], usage });
		}),
	});

	pi.registerTool({
		name: "message_agent",
		label: "Message Agent",
		description: `Send a message to another pi agent in herdr (by name).${parent ? " Leave target empty to report to your parent agent." : ""}`,
		parameters: Type.Object({
			target: Type.Optional(Type.String({ description: parent ? "Agent name; empty = your parent" : "Agent name" })),
			message: Type.String(),
		}),
		execute: (_id, p) => run(async () => {
			const target = p.target?.trim() || parent;
			if (!target) throw new Error("No target given.");
			const a = await herdr(["agent", "get", target]);
			const pane = a.result?.agent?.pane_id;
			if (!pane) throw new Error(`Agent "${p.target ?? "parent"}" not found.`);
			const from = selfName ? `"${selfName}"` : `main (${await where(self)})`;
			appendFileSync(inboxFile(pane), JSON.stringify({ from, text: p.message, at: Date.now() }) + "\n");
			return `Sent to ${p.target?.trim() ? `"${p.target}"` : "parent"}.`;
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
		description: "Close the tab/workspace of an agent this session spawned. A worktree stays on disk (with its branch). Only on the user's request or when the child reported it is done and the user agreed.",
		parameters: Type.Object({ name: Type.String() }),
		execute: (_id, p) => run(async () => {
			const s = spawned.get(p.name);
			if (!s) throw new Error(`"${p.name}" was not spawned by this session; not closing.`);
			if (s.workspace) {
				await herdr(["workspace", "close", s.workspace]);
				spawned.delete(p.name);
				return `Closed ${p.name} (workspace "${p.name}"). Worktree kept: ${s.path} (branch pi/${p.name}).`;
			}
			const a = await herdr(["agent", "get", p.name]);
			const tabId = a.result?.agent?.tab_id ?? a.result?.tab_id;
			if (!tabId) throw new Error(`No tab found for "${p.name}".`);
			await herdr(["tab", "close", tabId]);
			spawned.delete(p.name);
			return `Closed ${p.name} (tab "${p.name}").`;
		}),
	});
}
