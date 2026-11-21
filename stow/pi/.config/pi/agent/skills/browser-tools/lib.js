import puppeteer from "puppeteer-core";

export const PORT = 9222;
export const BROWSER_URL = `http://127.0.0.1:${PORT}`;

export async function connect() {
	return Promise.race([
		puppeteer.connect({ browserURL: BROWSER_URL, defaultViewport: null }),
		new Promise((_, reject) => setTimeout(() => reject(new Error("timeout")), 5000)),
	]).catch((e) => {
		console.error("✗ Could not connect to browser:", e.message);
		console.error("  Run: browser-start.js");
		process.exit(1);
	});
}

// The tab the user is looking at: visible + focused, else visible, else last.
export async function activePage(b) {
	const pages = (await b.pages()).filter((p) => !p.url().startsWith("devtools://"));
	if (!pages.length) return b.newPage();
	const states = await Promise.all(
		pages.map((p) =>
			p.evaluate(() => [document.visibilityState === "visible", document.hasFocus()]).catch(() => [false, false]),
		),
	);
	const i = states.findIndex(([v, f]) => v && f);
	if (i >= 0) return pages[i];
	const j = states.findIndex(([v]) => v);
	return pages[j >= 0 ? j : pages.length - 1];
}
