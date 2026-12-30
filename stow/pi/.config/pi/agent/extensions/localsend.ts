// Receive files and text from LocalSend directly in this pi session.
//   /localsend          toggle receiving; devices see "Pi · <session or folder>"
//   /localsend <name>   receive (or keep receiving) under your own name
// Opt-in per machine: only active where the LocalSend app is installed
// (dots setup localsend).
// Every request must be confirmed. Text and file paths only land in the input
// box, nothing is sent to the model until you press Enter.
// Runs next to the LocalSend app: own port (53318-53327), shared discovery port
// 53317/udp. If ufw blocks the port, a herdr pane asks for the sudo password to
// open it (pi itself runs in pi-sandbox and can't use sudo). The port is closed
// again when receiving stops or pi exits.
// Protocol v2.2: https://github.com/localsend/protocol
import { execFile } from "node:child_process";
import { createHash, randomUUID, X509Certificate } from "node:crypto";
import { createSocket, type Socket } from "node:dgram";
import { createWriteStream, existsSync } from "node:fs";
import { mkdir, readFile, rm, writeFile } from "node:fs/promises";
import type { IncomingMessage, ServerResponse } from "node:http";
import { createServer, request, type Server } from "node:https";
import { request as httpRequest } from "node:http";
import { homedir, hostname, networkInterfaces } from "node:os";
import { basename, dirname, extname, join } from "node:path";
import { Transform } from "node:stream";
import { pipeline } from "node:stream/promises";
import { promisify } from "node:util";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

const APP = "/usr/bin/localsend";
const GROUP = "224.0.0.167";
const DISCOVERY_PORT = 53317;
const FIRST_PORT = 53318;
const LAST_PORT = 53327;
const API = "/api/localsend/v2";
const SAVE_DIR = join(homedir(), "Downloads", "pi");
const IDENTITY_DIR = join(process.env.XDG_STATE_HOME || join(homedir(), ".local", "state"), "pi-localsend");
const MAX_JSON = 8 * 1024 * 1024;
const MAX_PATHS = 10;
const IDLE_MS = 2 * 60_000;
const FIREWALL_CHECK_MS = 1000;
/**
 * Typed into a herdr pane, so the user sees what gets root. Opens the port in
 * the foreground (errors stay visible, the pane only closes on success), then a
 * background watcher closes it as soon as nobody listens on it any more. That
 * covers stop, exit and crash with one password. The final sleep lets the
 * watcher detach before sudo tears down its terminal and kills what's left.
 */
const firewallCommand = (port: number) =>
	`sudo sh -c 'ufw allow ${port}/tcp comment localsend-pi && setsid -f sh -c "exec </dev/null >/dev/null 2>&1; `
	+ `while sleep 2; ss -Hltn sport = :${port} | grep -q .; do :; done; ufw delete allow ${port}/tcp" && sleep 1' && exit`;

interface IncomingFile {
	token: string;
	path: string;
	size: number;
	sha256?: string;
	state: "waiting" | "receiving" | "done";
}

interface Transfer {
	id: string;
	ip: string;
	sender: string;
	dir: string;
	files: Map<string, IncomingFile>;
	idle?: NodeJS.Timeout;
}

/** Remote text is shown in the terminal: drop control and bidi characters. */
const oneLine = (value: unknown, max = 120) =>
	String(value ?? "").replace(/[\p{Cc}\u202a-\u202e\u2066-\u2069]+/gu, " ").trim().slice(0, max);
const plainText = (value: string) =>
	value.replace(/\r\n?/g, "\n").replace(/[^\P{Cc}\n\t]/gu, "");

function formatSize(bytes: number): string {
	if (bytes < 1024) return `${bytes} B`;
	if (bytes < 1024 ** 2) return `${(bytes / 1024).toFixed(0)} KB`;
	if (bytes < 1024 ** 3) return `${(bytes / 1024 ** 2).toFixed(1)} MB`;
	return `${(bytes / 1024 ** 3).toFixed(1)} GB`;
}

/** Relative path below the transfer folder; folders are sent as "dir/file". */
function safePath(name: unknown, taken: Set<string>): string {
	const parts = String(name ?? "").split(/[/\\]+/)
		.map((part) => oneLine(part, 200))
		.filter((part) => part && part !== "." && part !== "..");
	const wanted = parts.length ? join(...parts) : "file";
	const ext = extname(wanted);
	let path = wanted;
	for (let i = 2; taken.has(path); i++) path = `${wanted.slice(0, wanted.length - ext.length)} (${i})${ext}`;
	taken.add(path);
	return path;
}

const ipOf = (req: IncomingMessage) => (req.socket.remoteAddress ?? "").replace(/^::ffff:/, "");

async function readJson(req: IncomingMessage): Promise<any> {
	const chunks: Buffer[] = [];
	let size = 0;
	for await (const chunk of req) {
		size += chunk.length;
		if (size > MAX_JSON) throw new Error("body too large");
		chunks.push(chunk);
	}
	return JSON.parse(Buffer.concat(chunks).toString("utf8"));
}

function reply(res: ServerResponse, status: number, body?: unknown) {
	if (res.headersSent || res.destroyed) return;
	res.writeHead(status, body === undefined ? {} : { "Content-Type": "application/json" });
	res.end(body === undefined ? undefined : JSON.stringify(body));
}

/**
 * Does ufw let other devices reach this TCP port? Reads the rule files, so no
 * sudo needed. undefined: rules not readable, can't tell.
 */
async function firewallOpen(port: number): Promise<boolean | undefined> {
	const read = (path: string) => readFile(path, "utf8").catch(() => undefined);
	const conf = await read("/etc/ufw/ufw.conf");
	if (!conf || !/^ENABLED=["']?yes/im.test(conf)) return conf === undefined ? undefined : true;
	const rules = await read("/etc/ufw/user.rules");
	if (rules === undefined) return undefined;
	// "### tuple ### allow tcp 53318:53327 0.0.0.0/0 any 0.0.0.0/0 in …", first match wins
	for (const [, action, proto, ports] of rules.matchAll(/^### tuple ### (\S+) (\S+) (\S+) .*\bin(?:_\S+)?(?: |$)/gm)) {
		if (action.startsWith("route:") || (proto !== "tcp" && proto !== "any")) continue;
		const matches = ports === "any" || ports.split(",").some((range) => {
			const [from, to = from] = range.split(":").map(Number);
			return port >= from && port <= to;
		});
		if (matches) return /^(allow|limit)/.test(action);
	}
	return /^DEFAULT_INPUT_POLICY=["']?ACCEPT/im.test((await read("/etc/default/ufw")) ?? "");
}

/**
 * One lasting certificate per port. Devices recognise each other by certificate
 * fingerprint and remember it: a new one on the same address is refused
 * ("fingerprint mismatch"), a shared one would merge parallel sessions.
 */
async function loadIdentity(port: number) {
	const file = join(IDENTITY_DIR, `${port}.pem`);
	let pems = await readFile(file, "utf8").catch(() => undefined);
	if (!pems) {
		const { stdout } = await promisify(execFile)("openssl", [
			"req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "-", "-out", "-",
			"-subj", "/CN=LocalSend User",
			// Backdated, so a phone with a slightly wrong clock still accepts it.
			"-not_before", "20200101000000Z", "-not_after", "20450101000000Z",
		]);
		pems = stdout;
		await mkdir(IDENTITY_DIR, { recursive: true, mode: 0o700 });
		await writeFile(file, pems, { mode: 0o600 });
	}
	const pem = (label: string) =>
		pems!.match(new RegExp(`-----BEGIN ${label}-----[\\s\\S]+?-----END ${label}-----`))?.[0];
	const key = pem("PRIVATE KEY");
	const cert = pem("CERTIFICATE");
	if (!key || !cert) throw new Error(`no valid certificate in ${file}, delete it and try again`);
	const fingerprint = createHash("sha256").update(new X509Certificate(cert).raw).digest("hex").toUpperCase();
	return { key, cert, fingerprint };
}

class Receiver {
	private ctx: ExtensionContext;
	private baseName: string;
	private identity!: Awaited<ReturnType<typeof loadIdentity>>;
	private server?: Server;
	private sockets: Socket[] = [];
	private timers: NodeJS.Timeout[] = [];
	private port = 0;
	private blocked = false;
	private stopped = false;
	private firewallTimer?: NodeJS.Timeout;
	private firewallManual = false;
	private asking?: { ip: string; abort: AbortController };
	private transfer?: Transfer;

	constructor(ctx: ExtensionContext, name: string) {
		this.ctx = ctx;
		this.baseName = name;
	}

	/** Parallel sessions with the same name stay distinguishable. */
	get alias() {
		const index = this.port - FIRST_PORT;
		return index > 0 ? `${this.baseName} (${index + 1})` : this.baseName;
	}

	async start() {
		await this.listen();
		await this.startDiscovery();
		this.announce();
		await this.checkFirewall();
		if (this.blocked && !this.stopped) await this.openFirewall();
	}

	/** Typing the password is the confirmation. */
	private async openFirewall() {
		try {
			const pane = process.env.HERDR_PANE_ID;
			if (process.env.HERDR_ENV !== "1" || !pane) throw new Error("not in herdr");
			const run = promisify(execFile);
			const { stdout } = await run("herdr", ["pane", "split", pane, "--direction", "down", "--ratio", "0.75", "--focus"], { timeout: 10_000 });
			const id = JSON.parse(stdout)?.result?.pane?.pane_id;
			if (!id) throw new Error("no pane");
			await run("herdr", ["pane", "run", id, firewallCommand(this.port)], { timeout: 10_000 });
		} catch {
			this.firewallManual = true;
		}
		if (!this.stopped) this.showStatus();
	}

	/** While the port is blocked, look again until the user has opened it. */
	private async checkFirewall() {
		const wasBlocked = this.blocked;
		this.blocked = (await firewallOpen(this.port)) === false;
		if (this.stopped) return;
		this.showStatus();
		if (this.blocked) {
			this.firewallTimer = setTimeout(() => void this.checkFirewall(), FIREWALL_CHECK_MS);
		} else if (wasBlocked) {
			this.ctx.ui.notify(`LocalSend: port ${this.port} is open now`, "info");
			this.announce();
		}
	}

	rename(name: string) {
		this.baseName = name;
		this.announce();
		this.showStatus();
	}

	stop() {
		this.stopped = true;
		clearTimeout(this.firewallTimer);
		this.asking?.abort.abort();
		if (this.transfer) this.finish(this.transfer);
		for (const timer of this.timers) clearTimeout(timer);
		for (const socket of this.sockets) socket.close();
		this.sockets = [];
		this.server?.close();
		this.server?.closeAllConnections();
		this.ctx.ui.setWidget("localsend", undefined);
	}

	private showStatus() {
		const { theme } = this.ctx.ui;
		const lines = [
			`${theme.fg(this.blocked ? "warning" : "success", "●")} LocalSend: receiving as ${theme.fg("accent", this.alias)}${theme.fg("dim", "  ·  /localsend to stop")}`,
		];
		if (this.blocked) {
			lines.push(this.firewallManual
				? `${theme.fg("warning", `  Firewall blocks port ${this.port}. Open it yourself:`)} ${theme.fg("accent", `sudo ufw allow ${this.port}/tcp`)}`
				: theme.fg("warning", `  Firewall blocks port ${this.port}. Enter your password in the pane below to open it.`));
		}
		this.ctx.ui.setWidget("localsend", lines);
	}

	private info() {
		return {
			alias: this.alias,
			version: "2.0",
			deviceModel: `Pi @ ${hostname()}`,
			deviceType: "headless",
			fingerprint: this.identity.fingerprint,
			port: this.port,
			protocol: "https",
			download: false,
		};
	}

	// ── Server ──────────────────────────────────────────────────────────────

	private async listen() {
		for (let port = FIRST_PORT; port <= LAST_PORT; port++) {
			const identity = await loadIdentity(port);
			const { key, cert } = identity;
			// requestTimeout 0: the default would cut off uploads after 5 minutes.
			const server = createServer({ key, cert, requestTimeout: 0 }, (req, res) => {
				this.handle(req, res).catch(() => reply(res, 500));
			});
			try {
				await new Promise<void>((resolve, reject) => {
					server.once("error", reject);
					server.listen(port, "0.0.0.0", resolve);
				});
			} catch (error: any) {
				if (error?.code === "EADDRINUSE") continue;
				throw error;
			}
			server.on("error", () => {});
			this.server = server;
			this.identity = identity;
			this.port = port;
			return;
		}
		throw new Error(`no free port in ${FIRST_PORT}-${LAST_PORT}`);
	}

	private async handle(req: IncomingMessage, res: ServerResponse) {
		const url = new URL(req.url ?? "/", "https://localhost");
		const route = `${req.method} ${url.pathname}`;
		if (route === `GET ${API}/info`) return reply(res, 200, this.info());
		if (route === `POST ${API}/register`) {
			req.resume();
			return reply(res, 200, this.info());
		}
		if (route === `POST ${API}/prepare-upload`) return this.prepare(req, res);
		if (route === `POST ${API}/upload`) return this.upload(req, res, url.searchParams);
		if (route === `POST ${API}/cancel`) {
			const ip = ipOf(req);
			if (this.asking?.ip === ip) this.asking.abort.abort();
			const transfer = this.transfer;
			if (transfer?.ip === ip && transfer.id === url.searchParams.get("sessionId")) this.finish(transfer);
			return reply(res, 200);
		}
		reply(res, 404);
	}

	private async prepare(req: IncomingMessage, res: ServerResponse) {
		if (this.asking || this.transfer) return reply(res, 409);
		const ip = ipOf(req);
		const abort = new AbortController();
		const asking = { ip, abort };
		this.asking = asking;
		// The sender gave up while the dialog is still open.
		res.on("close", () => { if (!res.writableEnded) abort.abort(); });

		try {
			let body: any;
			try { body = await readJson(req); } catch { return reply(res, 400); }
			const files = Object.entries<any>(body?.files ?? {});
			if (!files.length || files.some(([, f]) => !f || !Number.isSafeInteger(f.size) || f.size < 0)) {
				return reply(res, 400);
			}
			const sender = oneLine(body.info?.alias, 60) || ip;
			const ask = (title: string, text: string) =>
				this.ctx.ui.confirm(title, text, { signal: abort.signal });

			// A text message is a single text file whose preview is the whole text.
			const only = files.length === 1 ? files[0][1] : undefined;
			if (typeof only?.preview === "string" && String(only.fileType).startsWith("text")
				&& Buffer.byteLength(only.preview) === only.size) {
				const text = plainText(only.preview);
				const shown = text.length > 500 ? `${text.slice(0, 500)}…` : text;
				if (!(await ask(`LocalSend: insert text from ${sender}?`, shown)) || abort.signal.aborted) return reply(res, 403);
				reply(res, 204);
				this.insert(text);
				return;
			}

			const total = files.reduce((sum, [, f]) => sum + f.size, 0);
			const names = files.slice(0, 8).map(([, f]) => `${oneLine(f.fileName)} (${formatSize(f.size)})`);
			if (files.length > 8) names.push(`… and ${files.length - 8} more`);
			const what = `${files.length} file${files.length === 1 ? "" : "s"}, ${formatSize(total)}`;
			if (!(await ask(`LocalSend: accept ${what} from ${sender}?`, names.join("\n"))) || abort.signal.aborted) {
				return reply(res, 403);
			}

			const id = randomUUID();
			const dir = join(SAVE_DIR, `${new Date().toISOString().slice(0, 10)}-${id.slice(0, 8)}`);
			await mkdir(dir, { recursive: true, mode: 0o700 });
			const taken = new Set<string>();
			const transfer: Transfer = { id, ip, sender, dir, files: new Map() };
			for (const [fileId, f] of files) {
				transfer.files.set(fileId, {
					token: randomUUID(),
					path: join(dir, safePath(f.fileName, taken)),
					size: f.size,
					sha256: typeof f.sha256 === "string" ? f.sha256.toLowerCase() : undefined,
					state: "waiting",
				});
			}
			this.transfer = transfer;
			this.touch(transfer);
			reply(res, 200, {
				sessionId: id,
				files: Object.fromEntries([...transfer.files].map(([fileId, f]) => [fileId, f.token])),
			});
		} finally {
			if (this.asking === asking) this.asking = undefined;
		}
	}

	private async upload(req: IncomingMessage, res: ServerResponse, params: URLSearchParams) {
		const transfer = this.transfer;
		const file = transfer?.files.get(params.get("fileId") ?? "");
		if (!transfer || !file || transfer.id !== params.get("sessionId")
			|| file.token !== params.get("token") || transfer.ip !== ipOf(req)) return reply(res, 403);
		if (file.state !== "waiting") return reply(res, 409);

		file.state = "receiving";
		const hash = createHash("sha256");
		let received = 0;
		const meter = new Transform({
			transform: (chunk, _encoding, done) => {
				received += chunk.length;
				if (received > file.size) return done(new Error("more data than announced"));
				hash.update(chunk);
				this.touch(transfer);
				done(null, chunk);
			},
		});
		try {
			await mkdir(dirname(file.path), { recursive: true });
			await pipeline(req, meter, createWriteStream(file.path, { flags: "wx", mode: 0o600 }));
			if (received !== file.size) throw new Error("incomplete");
			if (file.sha256 && file.sha256 !== hash.digest("hex")) throw new Error("checksum");
		} catch (error: any) {
			file.state = "waiting"; // the sender may retry
			await rm(file.path, { force: true });
			return reply(res, error?.message === "checksum" ? 422 : 500);
		}
		file.state = "done";
		reply(res, 200);
		if ([...transfer.files.values()].every((f) => f.state === "done")) this.finish(transfer);
	}

	/** Without data for a while the sender is gone; free the slot. */
	private touch(transfer: Transfer) {
		clearTimeout(transfer.idle);
		transfer.idle = setTimeout(() => this.finish(transfer), IDLE_MS);
	}

	private finish(transfer: Transfer) {
		if (this.transfer !== transfer) return;
		this.transfer = undefined;
		clearTimeout(transfer.idle);
		const done = [...transfer.files.values()].filter((f) => f.state === "done").map((f) => f.path);
		const total = transfer.files.size;
		if (done.length < total) {
			this.ctx.ui.notify(`LocalSend: transfer from ${transfer.sender} stopped, ${done.length} of ${total} files received`, "warning");
		}
		if (!done.length) {
			void rm(transfer.dir, { recursive: true, force: true });
			return;
		}
		const paths = done.length > MAX_PATHS ? [transfer.dir] : done;
		this.insert(paths.map((path) => (/\s/.test(path) ? `"${path}"` : path)).join(" ") + " ");
	}

	private insert(text: string) {
		const current = this.ctx.ui.getEditorText();
		this.ctx.ui.pasteToEditor(current && !/\s$/.test(current) ? ` ${text}` : text);
	}

	// ── Discovery ───────────────────────────────────────────────────────────

	private async startDiscovery() {
		const addresses = Object.values(networkInterfaces()).flat()
			.filter((a) => a && a.family === "IPv4" && !a.internal).map((a) => a!.address);
		for (const address of addresses) {
			// One socket per interface; the port is shared with the LocalSend app.
			const socket = createSocket({ type: "udp4", reuseAddr: true });
			try {
				await new Promise<void>((resolve, reject) => {
					socket.once("error", reject);
					socket.bind(DISCOVERY_PORT, resolve);
				});
				socket.addMembership(GROUP, address);
				socket.setMulticastInterface(address);
				socket.setMulticastTTL(1);
			} catch {
				socket.close();
				continue;
			}
			socket.on("error", () => {});
			socket.on("message", (data, from) => this.onAnnouncement(data, from.address));
			this.sockets.push(socket);
		}
		if (!this.sockets.length) {
			this.stop();
			throw new Error("no network for discovery");
		}
	}

	private announce() {
		const message = Buffer.from(JSON.stringify({ ...this.info(), announce: true }));
		for (const delay of [0, 500, 2000]) { // UDP gets lost, as in the app
			this.timers.push(setTimeout(() => {
				for (const socket of this.sockets) socket.send(message, DISCOVERY_PORT, GROUP, () => {});
			}, delay));
		}
	}

	/** Another device is looking around: introduce this session to it. */
	private onAnnouncement(data: Buffer, ip: string) {
		let peer: any;
		try { peer = JSON.parse(data.toString("utf8")); } catch { return; }
		if (!peer?.announce || peer.fingerprint === this.identity.fingerprint) return;
		if (!Number.isInteger(peer.port) || peer.port < 1 || peer.port > 65535) return;
		const body = JSON.stringify(this.info());
		const options = {
			host: ip, port: peer.port, path: `${API}/register`, method: "POST", timeout: 3000, agent: false as const,
			headers: { "Content-Type": "application/json", "Content-Length": Buffer.byteLength(body) },
		};
		const req = peer.protocol === "http"
			? httpRequest(options)
			// Peers use self-signed certificates; only our own public info is sent.
			: request({ ...options, rejectUnauthorized: false, key: this.identity.key, cert: this.identity.cert });
		req.on("response", (res) => res.resume());
		req.on("timeout", () => req.destroy());
		req.on("error", () => {});
		req.end(body);
	}
}

export default function localsendExtension(pi: ExtensionAPI) {
	if (!existsSync(APP)) return;
	let receiver: Receiver | undefined;
	let starting = false;

	pi.registerCommand("localsend", {
		description: "Receive files and text from LocalSend in this session (toggle, optional name)",
		handler: async (args, ctx) => {
			if (!ctx.hasUI || starting) return;
			const custom = oneLine(args, 40);
			if (receiver && custom) {
				receiver.rename(custom);
				ctx.ui.notify(`LocalSend: now receiving as "${receiver.alias}"`, "info");
				return;
			}
			if (receiver) {
				receiver.stop();
				receiver = undefined;
				ctx.ui.notify("LocalSend: stopped receiving", "info");
				return;
			}
			starting = true;
			const next = new Receiver(ctx, custom || `Pi · ${oneLine(pi.getSessionName() || basename(ctx.cwd) || "/", 40)}`);
			try {
				await next.start();
				receiver = next;
				ctx.ui.notify(`LocalSend: receiving as "${next.alias}"`, "info");
			} catch (error: any) {
				next.stop();
				ctx.ui.notify(`LocalSend: ${error?.message ?? error}`, "error");
			} finally {
				starting = false;
			}
		},
	});

	pi.on("session_shutdown", async () => {
		receiver?.stop();
		receiver = undefined;
	});
}
