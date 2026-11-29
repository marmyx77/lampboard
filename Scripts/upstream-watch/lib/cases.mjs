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
  const named = new Set();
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
      else named.add(n.name.text);
    }
    if (ts.isImportSpecifier(n) && n.propertyName && BASE[n.propertyName.text]) aliases.set(n.name.text, BASE[n.propertyName.text]);
    ts.forEachChild(n, names);
  };
  names(source);

  // What a name holds where it is used: the declaration of the nearest block around it.
  const valueOf = (id) => {
    if (!named.has(id.text)) return null;
    for (let n = id.parent; n; n = n.parent) {
      for (const s of n.statements ?? []) {
        if (!ts.isVariableStatement(s)) continue;
        const d = s.declarationList.declarations.find((x) => ts.isIdentifier(x.name) && x.name.text === id.text && x.initializer);
        if (d && !(d.pos <= id.pos && id.end <= d.end)) return d.initializer;
      }
    }
    return null;
  };

  // A table named and written elsewhere in the file belongs to the case.
  const tableText = (e) => {
    let text = canonical(ts, e);
    const look = (n) => {
      const v = ts.isIdentifier(n) ? valueOf(n) : null;
      if (v) text += ` ${n.text}=${canonical(ts, v)}`;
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
      const name = ts.isVariableDeclarationList(n.initializer) && ts.isIdentifier(n.initializer.declarations[0].name) ? n.initializer.declarations[0].name.text : null;
      return ts.forEachChild(n, (c) => walk(c, path, c === n.statement ? [...loops, { over: n.expression, name }] : loops, tables));
    }
    if (ts.isCallExpression(n)) {
      const callee = n.expression;
      const loop = ts.isPropertyAccessExpression(callee) && callee.name.text === "forEach" ? callee.expression : null;
      if (loop && n.arguments.length) return n.arguments.forEach((a) => {
        const p = a.parameters?.[0]?.name;
        walk(a, path, [...loops, { over: loop, name: p && ts.isIdentifier(p) ? p.text : null }], tables);
      });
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

  // The rows of a table written out in the file, each with the title it runs under:
  // `it.each([{ name: "a" }])("$name")`, `for (const c of CASES) it(c.name)`. Null when
  // a row or a title is not all literals: then the table is one thing.
  const rowsOf = (n, t, r, loops, tables, path) => {
    const last = [...tables, ...loops.map((l) => l.over)].at(-1);
    if (!last || tables.length + loops.length !== 1) return null;
    const list = arrayOf(last);
    if (!list) return null;
    const rows = list.elements.map((e) => ({ title: rowTitle(n.arguments[0], t, e, loops[0]?.name), hash: digest(canonical(ts, e)) }));
    return rows.every((x) => x.title !== null) ? rows.map((x) => ({ title: [...path, x.title].join(SEPARATOR), hash: x.hash })) : null;
  };
  const unwrap = (e) => (ts.isAsExpression(e) || ts.isSatisfiesExpression(e) || ts.isParenthesizedExpression(e) ? unwrap(e.expression) : e);
  const arrayOf = (e) => {
    const x = unwrap(e);
    if (ts.isArrayLiteralExpression(x)) return x;
    const v = ts.isIdentifier(x) && valueOf(x);
    return v && ts.isArrayLiteralExpression(unwrap(v)) ? unwrap(v) : null;
  };
  const literal = (e) => {
    const x = e && unwrap(e);
    if (!x) return null;
    if (ts.isStringLiteralLike(x) || ts.isNumericLiteral(x)) return x.text;
    return x.kind === ts.SyntaxKind.TrueKeyword ? "true" : x.kind === ts.SyntaxKind.FalseKeyword ? "false" : null;
  };
  const field = (row, name) => {
    const x = unwrap(row);
    if (!ts.isObjectLiteralExpression(x)) return null;
    const p = x.properties.find((q) => ts.isPropertyAssignment(q) && q.name.getText(source).replace(/["']/g, "") === name);
    return p ? literal(p.initializer) : null;
  };
  const rowTitle = (first, t, row, loopName) => {
    if (t.literal) { // .each: $name, and %s by position
      let out = t.text, ok = true;
      out = out.replace(/\$([A-Za-z_]\w*)/g, (m, name) => { const v = field(row, name); if (v === null) ok = false; return v ?? m; });
      const cells = ts.isArrayLiteralExpression(unwrap(row)) ? unwrap(row).elements : [row];
      let at = 0;
      out = out.replace(/%([sdij])/g, (m, kind) => { const v = literal(cells[at]); at += 1; if (v === null || kind === "j") ok = false; return v ?? m; });
      return ok && out !== t.text ? out : null;
    }
    if (!loopName) return null;
    const value = (e) => {
      if (ts.isIdentifier(e)) return e.text === loopName ? literal(row) : null;
      return ts.isPropertyAccessExpression(e) && ts.isIdentifier(e.expression) && e.expression.text === loopName ? field(row, e.name.text) : null;
    };
    if (!ts.isTemplateExpression(first)) return value(first);
    let out = first.head.text;
    for (const span of first.templateSpans) {
      const v = value(span.expression);
      if (v === null) return null;
      out += v + span.literal.text;
    }
    return out;
  };

  const entry = (n, here, t, r, loops, tables, path) => {
    let hash, rows;
    return {
      // What is checked, apart from how it is called: the assertions, in their order.
      // Null for a case that only calls functions, or asserts nothing here: what it is
      // called with is then the whole of it.
      get asserts() {
        const out = [];
        let staged = false;
        const look = (x) => {
          if (ts.isAwaitExpression(x) || (ts.isIdentifier(x) && /^(vi|jest|render|screen)$/.test(x.text))) staged = true;
          if (ts.isCallExpression(x)) {
            let head = x.expression;
            while (ts.isPropertyAccessExpression(head) || ts.isCallExpression(head)) head = head.expression;
            if (ts.isIdentifier(head) && /^(expect|assert|expectTypeOf)/.test(head.text)) { out.push(canonical(ts, x)); return; }
          }
          ts.forEachChild(x, look);
        };
        ts.forEachChild(n, look);
        if (!staged || !out.length) return null;
        return digest([...out, ...[...tables, ...loops.map((l) => l.over)].map(tableText), ...r.modifiers.filter((m) => m === "skip" || m === "todo")].join(" "));
      },
      get rows() { return rows === undefined ? (rows = rowsOf(n, t, r, loops, tables, path)) : rows; },
      title: here.join(SEPARATOR), name: t.text, literal: t.literal, node: n,
      each: r.modifiers.includes("each") || r.modifiers.includes("for"), loop: loops.length > 0,
      off: r.modifiers.some((m) => ["skip", "todo", "fixme"].includes(m)),
      start: line(n.getStart(source)), end: line(n.end),
      get hash() {
        const parts = [...tables, ...loops.map((l) => l.over)].map(tableText);
        // The title is the name, not the behaviour: everything after it.
        hash ??= digest([...parts, ...r.modifiers.filter((m) => m === "skip" || m === "todo"), ...n.arguments.slice(1).map((a) => canonical(ts, a))].join(" "));
        return hash;
      },
    };
  };
  walk(source, [], [], []);
  return found;
}
