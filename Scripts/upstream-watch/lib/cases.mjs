// The test cases of a file: the full title (describe › it), what the case does and
// checks as a hash, and how sure the title is. Vitest, Jest, Playwright, node:test.
import { canonical, digest } from "./canon.mjs";

export const SEPARATOR = " › ";
const BASE = { describe: "group", suite: "group", it: "case", test: "case" };
const MODIFIERS = new Set(["only", "skip", "todo", "fails", "fail", "fixme", "concurrent", "sequential", "serial", "shuffle", "parallel", "each", "for", "skipIf", "runIf", "extend", "extends"]);
const APPLIED = new Set(["each", "for", "skipIf", "runIf", "extend", "extends"]);

export function testCases(ts, source) {
  const found = [];
  const aliases = new Map();
  const values = new Map();
  const line = (p) => source.getLineAndCharacterOfPosition(p).line + 1;

  // What an expression is: a group of cases, a case, or neither; and the tables it was
  // applied to on the way.
  const role = (e) => {
    if (ts.isParenthesizedExpression(e) || ts.isAsExpression(e) || ts.isNonNullExpression(e)) return role(e.expression);
    if (ts.isIdentifier(e)) {
      const kind = aliases.get(e.text) ?? BASE[e.text];
      return kind ? { kind, tables: [], modifiers: [] } : null;
    }
    if (ts.isConditionalExpression(e)) return role(e.whenTrue) ?? role(e.whenFalse);
    if (ts.isPropertyAccessExpression(e)) {
      if (e.name.text === "describe" && ts.isIdentifier(e.expression) && e.expression.text === "test") return { kind: "group", tables: [], modifiers: [] };
      const inner = role(e.expression);
      return inner && MODIFIERS.has(e.name.text) ? { ...inner, modifiers: [...inner.modifiers, e.name.text] } : null;
    }
    if (ts.isTaggedTemplateExpression(e)) {
      const inner = role(e.tag);
      return inner && inner.modifiers.at(-1) === "each" ? { ...inner, tables: [...inner.tables, e.template], applied: true } : null;
    }
    if (ts.isCallExpression(e)) {
      const inner = role(e.expression);
      if (!inner || !APPLIED.has(inner.modifiers.at(-1)) || inner.applied === inner.modifiers.length) return null;
      const table = ["each", "for"].includes(inner.modifiers.at(-1));
      return { ...inner, tables: table ? [...inner.tables, ...e.arguments] : inner.tables, applied: inner.modifiers.length };
    }
    return null;
  };

  const names = (n) => {
    if (ts.isVariableDeclaration(n) && ts.isIdentifier(n.name) && n.initializer) {
      const kind = role(n.initializer)?.kind;
      if (kind && !BASE[n.name.text]) aliases.set(n.name.text, kind);
      else if (!values.has(n.name.text)) values.set(n.name.text, n.initializer);
    }
    if (ts.isImportSpecifier(n) && n.propertyName && BASE[n.propertyName.text]) aliases.set(n.name.text, BASE[n.propertyName.text]);
    ts.forEachChild(n, names);
  };
  names(source);

  // A table named and written elsewhere in the file belongs to the case.
  const tableText = (e) => {
    let text = canonical(ts, e);
    const look = (n) => {
      if (ts.isIdentifier(n) && values.has(n.text)) text += ` ${n.text}=${canonical(ts, values.get(n.text))}`;
      else ts.forEachChild(n, look);
    };
    if (!ts.isArrayLiteralExpression(e)) look(e);
    return text;
  };

  const title = (e) => {
    if (!e) return null;
    if (ts.isStringLiteralLike(e)) return { text: e.text, literal: true };
    if (ts.isTemplateExpression(e)) {
      return { text: e.head.text + e.templateSpans.map((s) => `\${${s.expression.getText(source)}}${s.literal.text}`).join(""), literal: false };
    }
    if (ts.isBinaryExpression(e) && e.operatorToken.kind === ts.SyntaxKind.PlusToken) {
      const l = title(e.left), r = title(e.right);
      return l && r ? { text: l.text + r.text, literal: false } : null;
    }
    return { text: `\${${e.getText(source).replace(/\s+/g, " ").slice(0, 80)}}`, literal: false };
  };

  const walk = (n, path, loops, tables) => {
    if (ts.isForOfStatement(n) || ts.isForInStatement(n)) {
      return ts.forEachChild(n, (c) => walk(c, path, c === n.statement ? [...loops, n.expression] : loops, tables));
    }
    if (ts.isCallExpression(n)) {
      const callee = n.expression;
      const loop = ts.isPropertyAccessExpression(callee) && callee.name.text === "forEach" ? callee.expression : null;
      if (loop && n.arguments.length) return n.arguments.forEach((a) => walk(a, path, [...loops, loop], tables));
      const r = role(callee) ?? (ts.isPropertyAccessExpression(callee) && callee.name.text === "test" && ts.isIdentifier(callee.expression)
        && callee.expression.text === "t" ? { kind: "case", tables: [], modifiers: [] } : null);
      const body = n.arguments.find((a) => ts.isFunctionExpression(a) || ts.isArrowFunction(a));
      const t = n.arguments.length && (body ? n.arguments[0] !== body : r?.modifiers.includes("todo")) ? title(n.arguments[0]) : null;
      if (r && t && (body || n.arguments.length > 1 || r.modifiers.includes("todo"))) {
        const here = [...path, t.text];
        const all = [...tables, ...r.tables];
        if (r.kind === "case") {
          found.push(entry(n, here, t, r, loops, all, path));
          if (body) ts.forEachChild(body, (c) => walk(c, here, loops, all));
          return undefined;
        }
        return n.arguments.slice(1).forEach((a) => walk(a, here, loops, all));
      }
    }
    return ts.forEachChild(n, (c) => walk(c, path, loops, tables));
  };

  const entry = (n, here, t, r, loops, tables) => {
    let hash;
    return {
      title: here.join(SEPARATOR), name: t.text, literal: t.literal, node: n,
      each: r.modifiers.includes("each") || r.modifiers.includes("for"), loop: loops.length > 0,
      off: r.modifiers.some((m) => ["skip", "todo", "fixme"].includes(m)),
      start: line(n.getStart(source)), end: line(n.end),
      get hash() {
        const parts = [...tables, ...loops].map(tableText);
        // The title is the name, not the behaviour: everything after it.
        hash ??= digest([...parts, ...r.modifiers.filter((m) => m === "skip" || m === "todo"), ...n.arguments.slice(1).map((a) => canonical(ts, a))].join(" "));
        return hash;
      },
    };
  };
  walk(source, [], [], []);
  return found;
}
