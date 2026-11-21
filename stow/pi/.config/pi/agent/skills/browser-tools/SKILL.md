---
name: browser-tools
description: Drives the user's visible agent browser (Vivaldi, fixed persistent profile) via Chrome DevTools Protocol — open tabs, navigate, read console output and errors, inspect and change the DOM, run JS, take screenshots, let the user pick elements. Use during web development to check a running dev server (e.g. localhost), debug frontend errors, verify UI changes, or whenever the user says "browser", "look at the page", "check the console".
---

# Browser Tools

Scripts in `~/.config/pi/agent/skills/browser-tools/` (call them by full path, `B=~/.config/pi/agent/skills/browser-tools`).
They talk to one visible Vivaldi window on `:9222`. The profile is always the same:
`~/.local/share/pi-browser/profile` (logins and settings persist; it is NOT the user's main profile).
If `node_modules/` is missing, run `npm install` in that directory once.

## Workflow for web dev

1. Make sure the dev server runs (e.g. `pnpm dev`; read its output for the URL/port).
2. `$B/browser-start.js http://localhost:5173` — starts the browser if needed, opens the URL in a new tab and focuses it. Safe to call when already running.
3. After code changes: `$B/browser-console.js --reload --errors` to see what broke.
4. Inspect with `browser-eval.js`; use screenshots only for visual/layout questions.

All scripts act on the **active tab** (the one the user is looking at).

## Commands

```bash
$B/browser-start.js [url]                 # start browser (fixed profile); optional url → new tab
$B/browser-nav.js <url> [--new] [--reload]  # navigate active tab, or open new tab
$B/browser-console.js                     # console messages + exceptions logged so far
$B/browser-console.js --reload            # reload tab, capture everything from page load
$B/browser-console.js --errors            # only warnings/errors/exceptions
$B/browser-console.js --wait 5000         # listen longer (e.g. after triggering an action)
$B/browser-eval.js '<js>'                 # run JS in the page (async context), prints result
$B/browser-screenshot.js                  # screenshot of viewport → prints PNG path (read it)
$B/browser-pick.js "Click the broken button"  # user clicks elements, returns selectors
$B/browser-cookies.js                     # cookies of active tab
$B/browser-content.js <url>               # load url, return readable markdown
```

Use `browser-pick.js` when the user refers to "this button" / "that element" and you need a selector.

## Efficiency

- Prefer DOM inspection over screenshots.
- Batch work into one `browser-eval.js` call with an IIFE returning JSON:

```javascript
(() => {
  const btns = [...document.querySelectorAll('button, [role=button], input')]
    .map(e => ({ tag: e.tagName, text: e.textContent.trim(), id: e.id, cls: e.className }));
  return JSON.stringify({ title: document.title, btns, html: document.body.innerHTML.slice(0, 3000) }, null, 2);
})()
```

- Clicking then checking: `$B/browser-eval.js 'document.querySelector("#save").click()' && sleep 0.5 && $B/browser-console.js --errors`.
- Typing into framework-controlled inputs: set `.value` then dispatch `new Event('input', {bubbles: true})`.

## Notes

- Override browser/profile via env: `BROWSER_TOOLS_BIN`, `BROWSER_TOOLS_PROFILE`.
- Console history only covers the current page load; use `--reload` for a clean full capture.
- Based on badlogic/pi-skills browser-tools (MIT, see LICENSE).
