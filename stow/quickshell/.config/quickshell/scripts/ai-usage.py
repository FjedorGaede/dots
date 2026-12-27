#!/usr/bin/env python3
"""Prints AI provider usage as one JSON object (read by AiUsageService).

Credentials come from Pi's ~/.config/pi/agent/auth.json. For Anthropic, Claude
Code's ~/.claude/.credentials.json is read too (Pi's claude-bridge uses that
login, so Pi's own token goes stale); the token that expires later wins.
Both files are read-only, never written (Pi and Claude Code refresh their own
OAuth tokens). Tokens are never printed.

Output: {"anthropic": {...}, "openai-codex": {...}, "openrouter": {...}}, only providers with
credentials, plus "unknown": [names in auth.json without usage support]; each one is either
{"ok": true, ...} or {"ok": false, "error": "<short reason>"}.
"""
from datetime import datetime, timezone
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request

AUTH = os.path.expanduser("~/.config/pi/agent/auth.json")
CLAUDE_AUTH = os.path.expanduser("~/.claude/.credentials.json")
AGY_BIN = os.path.expanduser("~/.local/bin/agy")


def get(url, headers=None):
    req = urllib.request.Request(url, headers=headers or {})
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.load(r)


def claude_code_cred():
    """Claude Code's OAuth login in the shape of Pi's auth.json entry, or None."""
    try:
        with open(CLAUDE_AUTH) as f:
            c = json.load(f)["claudeAiOauth"]
        return {"access": c["accessToken"], "expires": c["expiresAt"]}
    except Exception:
        return None


def anthropic(cred):
    if time.time() * 1000 >= cred.get("expires", 0):
        return {"ok": False, "error": "token expired – start Claude Code or Pi"}
    d = get("https://api.anthropic.com/api/oauth/usage", {
        "Authorization": "Bearer " + cred["access"],
        "anthropic-beta": "oauth-2025-04-20",
    })

    def win(w):
        if not w:
            return None
        return {"percent": w.get("utilization"), "resetsAt": w.get("resets_at")}

    extra = d.get("extra_usage") or {}
    out = {
        "ok": True,
        "session": win(d.get("five_hour")),
        "weekly": win(d.get("seven_day")),
        "sonnet": win(d.get("seven_day_sonnet")),
        "opus": win(d.get("seven_day_opus")),
    }
    if extra.get("is_enabled"):
        div = 10 ** extra.get("decimal_places", 2)
        out["extra"] = {
            "used": (extra.get("used_credits") or 0) / div,
            "limit": (extra.get("monthly_limit") or 0) / div,
            "percent": extra.get("utilization"),
            "currency": extra.get("currency", ""),
        }
    return out


def openai_codex(cred):
    if time.time() * 1000 >= cred.get("expires", 0):
        return {"ok": False, "error": "token expired – start Pi"}
    headers = {
        "Authorization": "Bearer " + cred["access"],
        "User-Agent": "pi",
    }
    if cred.get("accountId"):
        headers["ChatGPT-Account-Id"] = cred["accountId"]
    d = get("https://chatgpt.com/backend-api/wham/usage", headers)
    rl = d.get("rate_limit") or {}

    def win(w):
        if not w:
            return None
        reset_at = w.get("reset_at")
        resets = (
            datetime.fromtimestamp(reset_at, tz=timezone.utc).isoformat()
            if reset_at is not None else None
        )
        return {"percent": w.get("used_percent"), "resetsAt": resets}

    return {
        "ok": True,
        "session": win(rl.get("primary_window")),
        "weekly": win(rl.get("secondary_window")),
    }


def openrouter(cred):
    h = {"Authorization": "Bearer " + cred["key"]}
    credits = get("https://openrouter.ai/api/v1/credits", h)["data"]
    key = get("https://openrouter.ai/api/v1/key", h)["data"]
    total, used = credits["total_credits"], credits["total_usage"]
    return {
        "ok": True,
        "total": total,
        "used": used,
        "remaining": total - used,
        "daily": key.get("usage_daily"),
        "weekly": key.get("usage_weekly"),
        "monthly": key.get("usage_monthly"),
    }


def antigravity():
    raw = subprocess.check_output([AGY_BIN, "-p", "/usage"], text=True, timeout=15)
    windows = []
    for line in raw.splitlines():
        parts = line.split("\t")
        if len(parts) < 4:
            continue
        group, kind, pct_str, reset = parts[0], parts[1], parts[2], parts[3]
        rem = float(pct_str.rstrip("%"))
        used = round(max(0.0, min(100.0, 100.0 - rem)), 1)
        g = "Gemini" if "Gemini" in group else "Claude/GPT"
        k = "Week" if "Weekly" in kind else "5h"
        windows.append({
            "label": f"{g} ({k})",
            "percent": used,
            "resetsAt": None if reset.startswith("1970-") else reset,
        })
    return {"ok": True, "windows": windows}


def run(fn, cred):
    try:
        return fn(cred)
    except urllib.error.HTTPError as e:
        return {"ok": False, "error": "HTTP %d" % e.code}
    except Exception as e:  # network down, bad JSON, …
        return {"ok": False, "error": type(e).__name__}


def main():
    try:
        with open(AUTH) as f:
            auth = json.load(f)
    except Exception:
        auth = {}
    creds = [c for c in (auth.get("anthropic"), claude_code_cred()) if c]
    if creds:
        auth["anthropic"] = max(creds, key=lambda c: c.get("expires", 0))
    # Only providers that have credentials; the rest is left out entirely
    providers = {
        "anthropic": anthropic,
        "openai-codex": openai_codex,
        "openrouter": openrouter,
    }
    out = {}
    for name, fn in providers.items():
        if auth.get(name):
            out[name] = run(fn, auth[name])
    if os.path.exists(AGY_BIN):
        out["antigravity"] = run(lambda _: antigravity(), None)
    # Providers in auth.json we have no usage code for (api_key-only google ignored)
    out["unknown"] = sorted(
        n for n in auth if n not in providers and n != "google"
    )
    json.dump(out, sys.stdout)


main()
