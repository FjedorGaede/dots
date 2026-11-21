#!/usr/bin/env node
// Start the agent browser (Vivaldi) with a fixed, persistent profile and CDP on :9222.
// Usage: browser-start.js [url]   — if already running, just opens url in a new tab.

import { spawn } from "node:child_process";
import { existsSync, mkdirSync, rmSync } from "node:fs";
import puppeteer from "puppeteer-core";
import { BROWSER_URL, PORT } from "./lib.js";

const BROWSER = process.env.BROWSER_TOOLS_BIN || "/usr/bin/vivaldi-stable";
const PROFILE = process.env.BROWSER_TOOLS_PROFILE || `${process.env.HOME}/.local/share/pi-browser/profile`;
const url = process.argv[2];

const tryConnect = () => puppeteer.connect({ browserURL: BROWSER_URL, defaultViewport: null }).catch(() => null);

let b = await tryConnect();
if (b) {
	console.log(`✓ Browser already running on :${PORT}`);
} else {
	if (!existsSync(BROWSER)) {
		console.error(`✗ Browser not found: ${BROWSER}`);
		process.exit(1);
	}
	mkdirSync(PROFILE, { recursive: true });
	for (const f of ["SingletonLock", "SingletonSocket", "SingletonCookie"]) rmSync(`${PROFILE}/${f}`, { force: true });

	spawn(
		BROWSER,
		[`--remote-debugging-port=${PORT}`, `--user-data-dir=${PROFILE}`, "--no-first-run", "--no-default-browser-check"],
		{ detached: true, stdio: "ignore" },
	).unref();

	for (let i = 0; i < 40 && !b; i++) {
		await new Promise((r) => setTimeout(r, 500));
		b = await tryConnect();
	}
	if (!b) {
		console.error("✗ Failed to connect to browser");
		process.exit(1);
	}
	console.log(`✓ Browser started on :${PORT} (profile: ${PROFILE})`);
}

if (url) {
	const p = await b.newPage();
	await p.goto(url, { waitUntil: "domcontentloaded" }).catch((e) => console.error("✗", e.message));
	await p.bringToFront();
	console.log("✓ Opened:", url);
}
await b.disconnect();
