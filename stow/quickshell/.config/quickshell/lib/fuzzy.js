.pragma library
// Subsequence fuzzy match (LAN device search; reusable for launchers).

// Score of `query` against `text`, or -1 for no match. "" matches everything.
// Consecutive characters and word starts score higher; shorter texts win ties.
function fuzzyScore(query, text) {
    query = query.toLowerCase();
    text = text.toLowerCase();
    if (query === "") return 1;
    let score = 0, ti = 0, streak = 0;
    for (let qi = 0; qi < query.length; qi++) {
        const idx = text.indexOf(query[qi], ti);
        if (idx === -1) return -1;
        if (idx === ti) {
            streak++;
            score += 2 + streak;          // consecutive chars
        } else {
            streak = 0;
            if (idx === 0 || /[^a-z0-9]/.test(text[idx - 1]))
                score += 4;               // word start
            else
                score += 1;
        }
        ti = idx + 1;
    }
    return score - text.length * 0.01;
}

// ── Typo-tolerant word search (dictation history) ──
// fuzzyScore() hits almost every long text, so prose is matched word by word.

// Lowercased words of `text`, without punctuation
function wordsOf(text) {
    return text.toLowerCase().split(/[\s.,;:!?"'`()\[\]{}<>\/\\|=+*#„“”‚‘’…–-]+/).filter(w => w);
}

// Typos allowed for a search word; short words would match half the language
function maxTypos(word) {
    return word.length >= 8 ? 2 : word.length >= 4 ? 1 : 0;
}

// True if `word` starts with something at most `max` typos away from `query`
// (prefix, so it matches while typing). Typo = wrong, missing, extra or two
// swapped letters.
function startsLike(query, word, max) {
    const n = query.length;
    const m = Math.min(word.length, n + max);
    if (m < n - max) return false;
    let before = [], prev = [], cur;
    for (let j = 0; j <= m; j++) prev.push(j);
    for (let i = 1; i <= n; i++) {
        cur = [i];
        let best = i;
        for (let j = 1; j <= m; j++) {
            const same = query[i - 1] === word[j - 1];
            let d = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (same ? 0 : 1));
            if (i > 1 && j > 1 && query[i - 1] === word[j - 2] && query[i - 2] === word[j - 1])
                d = Math.min(d, before[j - 2] + 1);
            cur.push(d);
            if (d < best) best = d;
        }
        if (best > max) return false;
        before = prev;
        prev = cur;
    }
    return Math.min(...prev) <= max;
}

// { word: true } for every word in `vocabulary` that is a near miss of `query`.
// Up to 5 letters the first one has to be right, else "kann" finds "dann".
function closeWords(query, vocabulary) {
    const max = maxTypos(query);
    const out = {};
    if (max === 0) return out;
    for (const w of vocabulary) {
        if (query.length < 6 && w[0] !== query[0]) continue;
        if (startsLike(query, w, max)) out[w] = true;
    }
    return out;
}
