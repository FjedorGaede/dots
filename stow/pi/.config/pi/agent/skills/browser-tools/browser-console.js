#!/usr/bin/env node
// Read console output + errors of the active tab.
// Usage: browser-console.js [--reload] [--wait ms] [--errors]
//   default   : messages buffered by the page so far, then listen 1s
//   --reload  : reload the tab first, capture everything from page load
//   --wait ms : how long to listen (default 1000, with --reload 3000)
//   --errors  : only warnings and errors

import { connect, activePage } from "./lib.js";

const args = process.argv.slice(2);
const reload = args.includes("--reload");
const onlyErrors = args.includes("--errors");
const wi = args.indexOf("--wait");
const wait = wi >= 0 ? Number(args[wi + 1]) : reload ? 3000 : 1000;

const b = await connect();
const p = await activePage(b);
const cdp = await p.createCDPSession();

const out = [];
const seen = new Set();
const add = (level, text, where = "") => {
	if (onlyErrors && !/^(error|warn|warning|exception)$/.test(level)) return;
	const line = `[${level}] ${text}${where ? `  (${where})` : ""}`;
	if (seen.has(line)) return; // guard against replay overlap
	seen.add(line);
	out.push(line);
};
const loc = (url, line) => {
	if (!url) return "";
	const u = url.replace(/^https?:\/\/[^/]+/, "");
	return `${u.length > 80 ? u.slice(0, 77) + "..." : u}:${line ?? "?"}`;
};

cdp.on("Runtime.consoleAPICalled", (e) => {
	const text = e.args.map((a) => a.value ?? a.description ?? a.unserializableValue ?? a.type).join(" ");
	const f = e.stackTrace?.callFrames?.[0];
	add(e.type === "warning" ? "warn" : e.type, text, f && loc(f.url, f.lineNumber + 1));
});
cdp.on("Runtime.exceptionThrown", ({ exceptionDetails: d }) =>
	add("exception", d.exception?.description ?? d.text, loc(d.url, d.lineNumber + 1)),
);
// Log domain: network failures, CSP, deprecations, etc. (also replays history)
cdp.on("Log.entryAdded", ({ entry: e }) => add(e.level === "verbose" ? "debug" : e.level, `${e.source}: ${e.text}`, e.url ? loc(e.url, e.lineNumber) : ""));

await cdp.send("Log.enable");
await cdp.send("Runtime.enable");

if (reload) {
	out.length = 0;
	seen.clear();
	await p.reload({ waitUntil: "load" }).catch(() => {});
}
await new Promise((r) => setTimeout(r, wait));

console.log(`# ${p.url()}`);
console.log(out.length ? out.join("\n") : "(no console output)");
await b.disconnect();
