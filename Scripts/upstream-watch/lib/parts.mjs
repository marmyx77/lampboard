// A part of a declaration too long to be one thing (a claim of nine hundred lines), or
// of a text that has no declarations: the statements, or the paragraphs, a behaviour
// was read at. A part is known by what it does, never by its line: it is still there
// when a piece doing the same is still inside the same declaration.
import { canonical, digest } from "./canon.mjs";

const isPiece = (ts, n) => ts.isStatement(n) && !ts.isBlock(n) || ts.isPropertyAssignment(n) || ts.isMethodDeclaration(n);

// The statements a range of lines covers: the largest wholly inside it, or the smallest
// the line is in.
export function piecesAt(ts, source, root, from, to = from) {
  const line = (p) => source.getLineAndCharacterOfPosition(p).line + 1;
  const inside = [];
  let holder = null;
  const walk = (n) => {
    const a = line(n.getStart(source)), b = line(n.end);
    if (b < from || a > to) return;
    if (n !== root && isPiece(ts, n)) {
      if (a >= from - 1 && b <= to + 1 && to > from) { inside.push(n); return; }
      if (a <= from && b >= to) holder = n;
    }
    ts.forEachChild(n, walk);
  };
  walk(root);
  return inside.length ? inside : holder ? [holder] : [];
}

export const pieceHash = (ts, n) => digest(canonical(ts, n));

export function pieceHashes(ts, root) {
  const found = new Set();
  const walk = (n) => { if (n !== root && isPiece(ts, n)) found.add(pieceHash(ts, n)); ts.forEachChild(n, walk); };
  walk(root);
  return found;
}

// Texts: sections by heading, paragraphs by what they say.
export const words = (text) => text.replace(/\s+/g, " ").trim();

export function paragraphs(text) {
  const found = [];
  let start = 0, lines = [];
  text.split("\n").concat([""]).forEach((l, i) => {
    if (l.trim()) { if (!lines.length) start = i + 1; lines.push(l); }
    else if (lines.length) { found.push({ start, end: i, hash: digest(words(lines.join(" "))) }); lines = []; }
  });
  return found;
}

export function sections(text) {
  const lines = text.split("\n"), found = [];
  let fenced = false;
  lines.forEach((l, i) => {
    if (/^\s*(```|~~~)/.test(l)) fenced = !fenced;
    const m = fenced ? null : l.match(/^(#{1,6})\s+(.*?)\s*#*$/);
    if (m) found.push({ path: m[2], level: m[1].length, start: i + 1 });
  });
  return found.map((s, i) => {
    const next = found.slice(i + 1).find((o) => o.level <= s.level);
    const end = next ? next.start - 1 : lines.length;
    return { ...s, end, kind: "Section", depth: 1, exported: true, hash: digest(words(lines.slice(s.start, end).join(" "))) };
  });
}

export const textHash = (text) => digest(words(text));
