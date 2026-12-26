#!/usr/bin/env python3
"""Tiny OpenAI-compatible local HTTP server applying phonetic/fuzzy glossary fixes for whispy."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import difflib
import json
import os
import re
from pathlib import Path

HOST = os.environ.get("WHISPY_FUZZY_HOST", "127.0.0.1")
PORT = int(os.environ.get("WHISPY_FUZZY_PORT", "18189"))
GLOSSARY_PATH = Path(
    os.environ.get(
        "WHISPY_GLOSSARY",
        Path.home() / ".config" / "whispy" / "glossary.txt",
    )
)


def load_glossary(path: Path) -> list[str]:
    if not path.exists():
        return []
    terms = []
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            terms.append(line)
    terms.sort(key=lambda t: (-len(t.split()), -len(t)))
    return terms


def phonetic_key(s: str) -> str:
    s = s.lower()
    s = re.sub(r"[^a-z0-9]", "", s)
    for a, b in [
        ("ph", "f"),
        ("ck", "k"),
        ("qu", "kw"),
        ("sch", "sh"),
        ("ch", "k"),
        ("ae", "e"),
        ("oe", "o"),
        ("ue", "u"),
        ("ai", "i"),
        ("ay", "i"),
        ("ei", "i"),
        ("ey", "i"),
        ("ie", "i"),
        ("y", "i"),
        ("v", "f"),
        ("w", "v"),
        ("c", "k"),
        ("z", "s"),
        ("d", "t"),
        ("b", "p"),
        ("g", "k"),
    ]:
        s = s.replace(a, b)
    s = re.sub(r"(.)\1+", r"\1", s)
    return s


def score_match(candidate: str, term: str) -> float:
    c_low = candidate.lower()
    t_low = term.lower()
    if c_low == t_low:
        return 1.0
    raw = difflib.SequenceMatcher(None, c_low, t_low).ratio()
    pc, pt = phonetic_key(candidate), phonetic_key(term)
    if not pc or not pt:
        return raw
    phon = difflib.SequenceMatcher(None, pc, pt).ratio()
    return max(raw, phon * 0.96 if abs(len(pc) - len(pt)) <= 2 else raw)


def apply_glossary(text: str, terms: list[str]) -> str:
    if not terms or not text:
        return text
    tokens = re.findall(r"[A-Za-zÄÖÜäöüß0-9._-]+|[^A-Za-zÄÖÜäöüß0-9._-]+", text)
    word_indices = [
        i for i, tok in enumerate(tokens) if re.match(r"^[A-Za-zÄÖÜäöüß0-9._-]+$", tok)
    ]

    i = 0
    while i < len(word_indices):
        matched = False
        for span in (2, 1):
            if i + span > len(word_indices):
                continue
            start_tok = word_indices[i]
            end_tok = word_indices[i + span - 1]
            if span == 2 and "".join(tokens[start_tok + 1 : end_tok]) != " ":
                continue
            cand = "".join(tokens[start_tok : end_tok + 1])
            if span == 1 and len(cand) < 4:
                continue

            best_term = None
            best_score = 0.0
            for term in terms:
                t_parts = term.split()
                t_words = len(t_parts)
                if span == 2 and t_words == 2:
                    c_parts = cand.split()
                    if score_match(c_parts[0], t_parts[0]) < 0.55 or score_match(c_parts[1], t_parts[1]) < 0.55:
                        continue
                elif span == 2 and t_words == 1:
                    if len(term) < 6:
                        continue
                elif span == 1 and t_words == 2:
                    if len(cand) < 6:
                        continue
                elif t_words != span:
                    continue
                sc = score_match(cand, term)
                if sc > best_score:
                    best_score = sc
                    best_term = term

            threshold = 0.84 if span == 2 else (0.83 if len(cand) >= 7 else 0.86)
            if best_term and best_score >= threshold:
                tokens[start_tok] = best_term
                for k in range(start_tok + 1, end_tok + 1):
                    tokens[k] = ""
                i += span
                matched = True
                break
        if not matched:
            i += 1

    return "".join(tokens)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        return  # quiet

    def _send_json(self, code: int, obj: dict) -> None:
        body = json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:
        if self.path in ("/health", "/v1/models"):
            self._send_json(200, {"status": "ok", "data": [{"id": "fuzzy"}]})
        else:
            self._send_json(404, {"error": "not found"})

    def do_POST(self) -> None:
        if self.path != "/v1/chat/completions":
            self._send_json(404, {"error": "not found"})
            return
        length = int(self.headers.get("Content-Length", "0"))
        raw_body = self.rfile.read(length)
        try:
            req = json.loads(raw_body.decode("utf-8"))
        except Exception:
            self._send_json(400, {"error": "invalid json"})
            return

        messages = req.get("messages") or []
        text = ""
        for msg in reversed(messages):
            if msg.get("role") == "user":
                text = msg.get("content") or ""
                break

        fixed = apply_glossary(text, load_glossary(GLOSSARY_PATH))
        self._send_json(
            200,
            {
                "id": "whispy-fuzzy",
                "object": "chat.completion",
                "model": req.get("model") or "fuzzy",
                "choices": [
                    {
                        "index": 0,
                        "message": {"role": "assistant", "content": fixed},
                        "finish_reason": "stop",
                    }
                ],
            },
        )


def main() -> None:
    server = ThreadingHTTPServer((HOST, PORT), Handler)
    server.serve_forever()


if __name__ == "__main__":
    main()
