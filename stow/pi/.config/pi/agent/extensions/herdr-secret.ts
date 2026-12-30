// Request a token/secret from the user via a focused herdr split pane.
// The secret is read silently (no echo, no chat/context exposure) and written
// deterministically to a file, .env key, sops file, or stdin of a command.
// Only active inside herdr (HERDR_ENV=1).
import { execFile } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { isAbsolute, join, resolve } from "node:path";
import { promisify } from "node:util";
import { StringEnum } from "@earendil-works/pi-ai";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

const execFileAsync = promisify(execFile);
const SECRETS_DIR = join(homedir(), ".cache/pi-herdr/secrets");
const POLL_MS = 250;
const PANE_CHECK_EVERY = 8; // every ~2s

const text = (t: string, isError = false) => ({
	content: [{ type: "text" as const, text: t }],
	details: {},
	isError,
});

const sq = (s: string) => `'${s.replace(/'/g, `'\\''`)}'`;

function toSopsKey(key: string): string {
	const trimmed = key.trim();
	if (trimmed.startsWith("[")) return trimmed;
	return trimmed
		.split(".")
		.filter(Boolean)
		.map((part) => `[${JSON.stringify(part)}]`)
		.join("");
}

function buildWriteSnippet(opts: {
	mode: "file" | "env" | "sops" | "command";
	targetPath?: string;
	key?: string;
	command?: string;
	newline?: boolean;
}): string {
	if (opts.mode === "file") {
		const p = sq(opts.targetPath!);
		const py = opts.newline
			? `import os, sys; p = sys.argv[1]; d = os.path.dirname(p); d and os.makedirs(d, exist_ok=True); fd = os.open(p, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600); os.write(fd, (sys.stdin.read() + "\\n").encode()); os.close(fd)`
			: `import os, sys; p = sys.argv[1]; d = os.path.dirname(p); d and os.makedirs(d, exist_ok=True); fd = os.open(p, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600); os.write(fd, sys.stdin.read().encode()); os.close(fd)`;
		return `printf '%s' "$SECRET" | python3 -c ${sq(py)} ${p}`;
	}

	if (opts.mode === "env") {
		const p = sq(opts.targetPath!);
		const k = sq(opts.key!);
		const py = [
			"import os, re, sys",
			"p, k = sys.argv[1], sys.argv[2]",
			"v = sys.stdin.read()",
			"q = v if re.fullmatch(r'[A-Za-z0-9_./:@+-]+', v) else \"'\" + v.replace(\"'\", \"'\\\"'\\\"'\") + \"'\"",
			"line = f'{k}={q}\\n'",
			"d = os.path.dirname(p)",
			"d and os.makedirs(d, exist_ok=True)",
			"lines = open(p, 'r', encoding='utf-8').readlines() if os.path.exists(p) else []",
			"pat = re.compile(rf'^\\s*(?:export\\s+)?{re.escape(k)}=')",
			"replaced = False",
			"out = []",
			"for l in lines:",
			"    if not replaced and pat.match(l):",
			"        out.append(line); replaced = True",
			"    else:",
			"        out.append(l)",
			"if not replaced:",
			"    if out and not out[-1].endswith('\\n'): out[-1] += '\\n'",
			"    out.append(line)",
			"fd = os.open(p, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)",
			"os.write(fd, ''.join(out).encode('utf-8'))",
			"os.close(fd)",
		].join("\n");
		return `printf '%s' "$SECRET" | python3 -c ${sq(py)} ${p} ${k}`;
	}

	if (opts.mode === "sops") {
		const p = sq(opts.targetPath!);
		const sopsKey = sq(toSopsKey(opts.key!));
		const py = [
			"import json, subprocess, sys",
			"p, k = sys.argv[1], sys.argv[2]",
			"v = sys.stdin.read()",
			"subprocess.run(['sops', '--set', f'{k} {json.dumps(v)}', p], check=True)",
		].join("\n");
		return `printf '%s' "$SECRET" | python3 -c ${sq(py)} ${p} ${sopsKey}`;
	}

	// command: secret is piped to stdin
	return `printf '%s' "$SECRET" | bash -c ${sq(opts.command!)}`;
}

function buildRunnerScript(opts: {
	label: string;
	targetDesc: string;
	statusFile: string;
	writeSnippet: string;
}): string {
	return `#!/usr/bin/env bash
set -uo pipefail
STATUS_FILE=${sq(opts.statusFile)}

on_abort() {
  printf 'aborted' > "$STATUS_FILE"
  exit 130
}
trap on_abort INT TERM HUP

printf '\\n  Secret: %s\\n  Target: %s\\n  (hidden input — Enter to save, Ctrl+C to cancel)\\n\\n> ' ${sq(opts.label)} ${sq(opts.targetDesc)}
if ! IFS= read -rs SECRET; then
  printf '\\n'
  printf 'aborted' > "$STATUS_FILE"
  exit 130
fi
printf '\\n'

if [[ -z "$SECRET" ]]; then
  printf 'Empty input — cancelled.\\n'
  printf 'empty' > "$STATUS_FILE"
  sleep 0.4
  exit 1
fi

set +e
${opts.writeSnippet}
rc=$?
unset SECRET
set -e

if [[ $rc -eq 0 ]]; then
  printf 'Saved.\\n'
  printf 'ok' > "$STATUS_FILE"
  exit 0
else
  printf 'Failed (exit %d). Press Enter to close...\\n' "$rc"
  printf 'error:%d' "$rc" > "$STATUS_FILE"
  read -r _ || true
  exit "$rc"
fi
`;
}

async function paneExists(paneId: string): Promise<boolean> {
	try {
		await execFileAsync("herdr", ["pane", "get", paneId], { timeout: 5_000 });
		return true;
	} catch {
		return false;
	}
}

export default function herdrSecret(pi: ExtensionAPI) {
	if (process.env.HERDR_ENV !== "1" || !process.env.HERDR_PANE_ID) return;
	const selfPane = process.env.HERDR_PANE_ID;

	pi.registerTool({
		name: "request_secret",
		label: "Request Secret",
		description:
			"Prompt the user for a token, API key, or secret in a focused herdr split pane and write it directly to the target (file, .env key, sops file, or stdin of a command). Never exposes the secret to chat or model context.",
		promptGuidelines: [
			"Use request_secret whenever you need a token, API key, password, or secret from the user instead of asking them to paste it in chat or edit files manually.",
		],
		parameters: Type.Object({
			label: Type.String({ description: "Short name shown in the prompt (e.g. 'GitHub Token', 'OpenAI API Key')" }),
			mode: StringEnum(["file", "env", "sops", "command"] as const, {
				description: "Where to write the secret: 'file' (raw file), 'env' (KEY=VALUE in env file), 'sops' (sops --set), or 'command' (piped to stdin)",
			}),
			path: Type.Optional(
				Type.String({ description: "Target file path (required for mode 'file', 'env', 'sops'; relative paths resolve against cwd)" }),
			),
			key: Type.Optional(
				Type.String({ description: "Key name for 'env' (e.g. 'API_TOKEN') or key path for 'sops' (e.g. 'api_token', 'services.foo.token', or '[\"a\"][\"b\"]')" }),
			),
			command: Type.Optional(
				Type.String({ description: "Shell command for mode 'command'; receives the secret on stdin" }),
			),
			newline: Type.Optional(
				Type.Boolean({ description: "Append a trailing newline in mode 'file' (default: false)" }),
			),
			direction: Type.Optional(
				StringEnum(["right", "down"] as const, { description: "Split direction (default: 'right')" }),
			),
		}),
		async execute(_toolCallId, params, signal, onUpdate, ctx) {
			if (params.mode !== "command" && !params.path) {
				return text(`Missing 'path' for mode '${params.mode}'.`, true);
			}
			if ((params.mode === "env" || params.mode === "sops") && !params.key) {
				return text(`Missing 'key' for mode '${params.mode}'.`, true);
			}
			if (params.mode === "command" && !params.command) {
				return text("Missing 'command' for mode 'command'.", true);
			}
			if (params.mode === "env" && !/^[A-Za-z_][A-Za-z0-9_]*$/.test(params.key!)) {
				return text(`Invalid env key name: ${params.key}`, true);
			}

			const targetPath = params.path
				? isAbsolute(params.path)
					? params.path
					: resolve(ctx.cwd, params.path)
				: undefined;

			const targetDesc =
				params.mode === "file"
					? targetPath!
					: params.mode === "env"
						? `${targetPath} (${params.key})`
						: params.mode === "sops"
							? `sops ${targetPath} ${toSopsKey(params.key!)}`
							: `stdin -> ${params.command}`;

			mkdirSync(SECRETS_DIR, { recursive: true, mode: 0o700 });
			const reqDir = mkdtempSync(join(SECRETS_DIR, "req-"));
			const scriptFile = join(reqDir, "run.sh");
			const statusFile = join(reqDir, "status");

			const writeSnippet = buildWriteSnippet({
				mode: params.mode,
				targetPath,
				key: params.key,
				command: params.command,
				newline: params.newline,
			});

			writeFileSync(
				scriptFile,
				buildRunnerScript({ label: params.label, targetDesc, statusFile, writeSnippet }),
				{ mode: 0o700 },
			);

			let childPane: string | undefined;
			pi.events.emit("herdr:blocked", { active: true, label: `Secret: ${params.label}` });

			try {
				const direction = params.direction ?? "right";
				const { stdout } = await execFileAsync(
					"herdr",
					["pane", "split", selfPane, "--direction", direction, "--cwd", ctx.cwd, "--focus"],
					{ timeout: 10_000 },
				);
				childPane = JSON.parse(stdout)?.result?.pane?.pane_id;
				if (!childPane) return text("Failed to open herdr split pane.", true);

				await execFileAsync("herdr", ["pane", "run", childPane, `bash ${sq(scriptFile)} && exit`], {
					timeout: 10_000,
				});

				onUpdate?.({
					content: [{ type: "text", text: `Waiting for '${params.label}' in herdr pane (${targetDesc})...` }],
					details: {},
				});

				let ticks = 0;
				while (true) {
					if (existsSync(statusFile)) {
						const status = readFileSync(statusFile, "utf8").trim();
						if (status === "ok") {
							return text(`Secret '${params.label}' saved to ${targetDesc}.`);
						}
						if (status === "empty") {
							return text("Cancelled: empty input.", true);
						}
						if (status === "aborted") {
							return text("Cancelled by user.", true);
						}
						return text(`Failed to save secret (${status}).`, true);
					}

					if (signal?.aborted) {
						await execFileAsync("herdr", ["pane", "close", childPane], { timeout: 5_000 }).catch(() => {});
						return text("Aborted.", true);
					}

					ticks += 1;
					if (ticks % PANE_CHECK_EVERY === 0 && !(await paneExists(childPane))) {
						if (existsSync(statusFile)) continue;
						return text("Cancelled: secret pane was closed.", true);
					}

					await new Promise((r) => setTimeout(r, POLL_MS));
				}
			} catch (err: any) {
				if (childPane) {
					await execFileAsync("herdr", ["pane", "close", childPane], { timeout: 5_000 }).catch(() => {});
				}
				return text(`request_secret failed: ${err?.message ?? String(err)}`, true);
			} finally {
				pi.events.emit("herdr:blocked", { active: false });
				rmSync(reqDir, { recursive: true, force: true });
			}
		},
	});
}
