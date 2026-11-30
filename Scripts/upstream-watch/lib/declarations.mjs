// The declarations of a file, by name: functions, classes and their members, types,
// values, the members of an object a factory returns, the routes of a router. A name
// is a path (`issueService.update`); the same path twice in one file is one name with
// two declarations, told apart by what they do.
import { canonical, digest } from "./canon.mjs";

const ROUTES = new Set(["get", "post", "put", "patch", "delete", "use", "all"]);

export function parse(ts, path, text) {
  const kind = /x$/.test(path) ? ts.ScriptKind.TSX : /\.[cm]?js$/.test(path) ? ts.ScriptKind.JS : ts.ScriptKind.TS;
  return ts.createSourceFile(path, text, ts.ScriptTarget.Latest, true, kind);
}

export function declarations(ts, source) {
  const found = [];
  const lineOf = (position) => source.getLineAndCharacterOfPosition(position).line + 1;

  const add = (node, path, name, extra = {}) => {
    let hash;
    found.push({
      path, node, kind: ts.SyntaxKind[node.kind], depth: path.split(".").length,
      start: lineOf(node.getStart(source)), end: lineOf(node.end),
      exported: isExported(ts, node), ...extra,
      get canon() { return canonical(ts, node, { self: name }); },
      get hash() { return (hash ??= digest(this.canon)); },
    });
  };

  const walk = (node, path) => {
    const name = nameOf(ts, source, node);
    let inside = path;
    if (name !== null) {
      inside = path ? `${path}.${name}` : name;
      if (!isOverload(ts, node)) add(node, inside, name);
    }
    ts.forEachChild(node, (child) => walk(child, inside));
  };
  walk(source, "");
  return found;
}

// A signature with its implementation beside it says nothing of its own.
function isOverload(ts, node) {
  if (!ts.isFunctionDeclaration(node) && !ts.isMethodDeclaration(node)) return false;
  if (node.body || !node.parent) return false;
  const siblings = node.parent.statements ?? node.parent.members ?? [];
  return siblings.some((s) => s !== node && s.body && s.name?.getText?.() === node.name?.getText?.());
}

function isExported(ts, node) {
  let n = node;
  if (ts.isVariableDeclaration(n)) n = n.parent?.parent;
  return Boolean(n?.modifiers?.some((m) => m.kind === ts.SyntaxKind.ExportKeyword)) || ts.isExportAssignment(node);
}

export function nameOf(ts, source, n) {
  if (ts.isFunctionDeclaration(n) || ts.isClassDeclaration(n)) return n.name ? n.name.text : "default";
  if (ts.isInterfaceDeclaration(n) || ts.isTypeAliasDeclaration(n) || ts.isEnumDeclaration(n)) return n.name.text;
  if (ts.isModuleDeclaration(n)) return n.name.text;
  if (ts.isVariableDeclaration(n)) {
    if (ts.isCatchClause(n.parent)) return null;
    return n.name.getText(source).replace(/\s+/g, "");
  }
  if (ts.isConstructorDeclaration(n)) return "constructor";
  if (ts.isGetAccessor(n)) return `get ${keyText(ts, source, n.name)}`;
  if (ts.isSetAccessor(n)) return `set ${keyText(ts, source, n.name)}`;
  if (ts.isMethodDeclaration(n) || ts.isPropertyDeclaration(n) || ts.isPropertyAssignment(n)
    || ts.isPropertySignature(n) || ts.isMethodSignature(n) || ts.isEnumMember(n)) return keyText(ts, source, n.name);
  if (ts.isExportAssignment(n)) return "default";
  if (ts.isCallExpression(n)) return routeName(ts, n);
  return null;
}

function keyText(ts, source, name) {
  if (ts.isIdentifier(name) || ts.isStringLiteral(name) || ts.isNumericLiteral(name) || ts.isPrivateIdentifier(name)) return name.text;
  return name.getText(source).replace(/\s+/g, "");
}

// `router.post("/agents/:id", …)` is a declaration called `POST /agents/:id`.
function routeName(ts, n) {
  const callee = n.expression;
  if (!ts.isPropertyAccessExpression(callee) || !ROUTES.has(callee.name.text) || n.arguments.length < 2) return null;
  const first = n.arguments[0];
  return ts.isStringLiteralLike(first) && first.text.startsWith("/") ? `${callee.name.text.toUpperCase()} ${first.text}` : null;
}

// The declarations a line is in, the smallest first.
export function around(list, line) {
  return list.filter((d) => d.start <= line && line <= d.end).sort((a, b) => (a.end - a.start) - (b.end - b.start) || b.depth - a.depth);
}
