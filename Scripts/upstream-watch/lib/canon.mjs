// What a piece of code does, as one string: the syntax tree without comments,
// formatting, types on values, the names of locals, or its own name. Two pieces with
// the same string behave alike; a difference is a difference in what is done.
//
// Left out on purpose, so that it is not reported: comments, white space, quotes,
// parentheses, semicolons, trailing commas, `export`, visibility, `const` or `let`,
// type annotations on values, `as`, `satisfies`, `!`, the classes and styles of a page,
// log lines, the notifications and locks of their database, and what a local is called.
// Kept: every literal, every call, every property name, the order of statements, and
// the whole of an interface, a type or an enum.
import { createHash } from "node:crypto";

const DROPPED_MODIFIERS = new Set(["ExportKeyword", "DefaultKeyword", "DeclareKeyword", "PublicKeyword",
  "PrivateKeyword", "ProtectedKeyword", "ReadonlyKeyword", "OverrideKeyword", "ConstKeyword"]);

const LOOKS = new Set(["className", "style", "data-testid", "data-slot"]);

// The plumbing of their database, and what is only told to a log: a statement that
// notifies or locks inside a transaction, or writes a log line.
function isPlumbing(ts, n) {
  if (!ts.isExpressionStatement(n)) return false;
  let e = n.expression;
  if (ts.isAwaitExpression(e) || ts.isVoidExpression(e)) e = e.expression;
  if (!ts.isCallExpression(e)) return false;
  if (ts.isPropertyAccessExpression(e.expression)) return ts.isIdentifier(e.expression.expression) && /^(log|logger|console)$/.test(e.expression.expression.text);
  const first = e.arguments[0];
  return ts.isIdentifier(e.expression) && /^(notify|lock|publish)[A-Z]/.test(e.expression.text) && Boolean(first) && ts.isIdentifier(first) && /^(tx|db|txDb|dbOrTx|executor)$/.test(first.text);
}

export const digest = (text) => createHash("sha1").update(text).digest("hex").slice(0, 12);

export function canonical(ts, root, { self = null } = {}) {
  const K = ts.SyntaxKind;
  const out = [];
  let next = 0;
  const scopes = [];
  const typesMatter = ts.isInterfaceDeclaration(root) || ts.isTypeAliasDeclaration(root)
    || ts.isTypeElement(root) || ts.isEnumDeclaration(root);

  const bind = (scope, name) => {
    if (!name) return;
    if (ts.isIdentifier(name)) scope.set(name.text, scope.get(name.text) ?? { id: 0 });
    else if (name.elements) for (const e of name.elements) if (!ts.isOmittedExpression(e)) bind(scope, e.name);
  };
  const bindList = (scope, list) => { for (const d of list.declarations) bind(scope, d.name); };
  const bindStatements = (scope, statements) => {
    for (const s of statements) {
      if (ts.isVariableStatement(s)) bindList(scope, s.declarationList);
      else if ((ts.isFunctionDeclaration(s) || ts.isClassDeclaration(s) || ts.isInterfaceDeclaration(s)
        || ts.isTypeAliasDeclaration(s) || ts.isEnumDeclaration(s)) && s.name) bind(scope, s.name);
    }
  };
  const scopeOf = (n) => {
    const scope = new Map();
    if (n.typeParameters) for (const p of n.typeParameters) bind(scope, p.name);
    if (ts.isFunctionLike(n) && n.parameters) {
      for (const p of n.parameters) bind(scope, p.name);
      if (ts.isFunctionExpression(n) && n !== root) bind(scope, n.name);
    } else if (ts.isBlock(n) || ts.isModuleBlock(n)) bindStatements(scope, n.statements);
    else if (ts.isCaseBlock(n)) for (const c of n.clauses) bindStatements(scope, c.statements);
    else if ((ts.isForStatement(n) || ts.isForOfStatement(n) || ts.isForInStatement(n))
      && n.initializer && ts.isVariableDeclarationList(n.initializer)) bindList(scope, n.initializer);
    else if (ts.isCatchClause(n) && n.variableDeclaration) bind(scope, n.variableDeclaration.name);
    return scope.size ? scope : null;
  };
  const reference = (text) => {
    for (let i = scopes.length - 1; i >= 0; i -= 1) {
      const found = scopes[i].get(text);
      if (found) { found.id ||= (next += 1); return `$${found.id}`; }
    }
    return text === self ? "$self" : text;
  };
  const key = (name) => {
    if (!name) return;
    if (ts.isComputedPropertyName(name)) { out.push("["); visit(name.expression); out.push("]"); }
    else out.push(`.${name.text ?? name.getText()}`);
  };
  const open = (n) => out.push(`(${K[n.kind]}`);
  const children = (n, skip) => ts.forEachChild(n, (c) => { if (!skip?.has(c)) visit(c); });

  function visit(n) {
    if (DROPPED_MODIFIERS.has(K[n.kind])) return;
    if (ts.isParenthesizedExpression(n) || ts.isNonNullExpression(n) || ts.isAsExpression(n)
      || ts.isSatisfiesExpression(n) || ts.isTypeAssertionExpression?.(n)) return visit(n.expression);
    if (!typesMatter) {
      if (ts.isTypeNode(n) && !ts.isExpressionWithTypeArguments(n)) return;
      if (ts.isTypeParameterDeclaration(n)) return;
    }
    if (ts.isEmptyStatement(n)) return;
    if (n !== root && isPlumbing(ts, n)) return;
    // How a page looks: its classes and its styles are nothing to a Swift one.
    if (ts.isJsxAttribute(n) && LOOKS.has(n.name.getText())) return;
    const scope = scopeOf(n);
    if (scope) scopes.push(scope);
    emit(n);
    if (scope) scopes.pop();
  }

  function emit(n) {
    if (ts.isIdentifier(n)) return out.push(reference(n.text));
    if (ts.isPrivateIdentifier(n)) return out.push(n.text);
    if (ts.isStringLiteral(n) || ts.isNoSubstitutionTemplateLiteral(n)) return out.push(JSON.stringify(n.text));
    if (ts.isNumericLiteral(n) || ts.isBigIntLiteral(n)) return out.push(n.text);
    if (ts.isRegularExpressionLiteral(n)) return out.push(n.text);
    if (ts.isTemplateHead(n) || ts.isTemplateMiddle(n) || ts.isTemplateTail(n)) return out.push(JSON.stringify(n.text));
    if (ts.isJsxText(n)) {
      const text = n.text.replace(/\s+/g, " ").trim();
      if (text) out.push(JSON.stringify(text));
      return;
    }
    open(n);
    emitInside(n);
    out.push(")");
  }

  function emitInside(n) {
    const named = (skipName) => {
      // A declaration's own name: a binding when it is local, $self when it is the root.
      if (n === root) out.push("$self"); else if (n.name) skipName(n.name);
      children(n, new Set([n.name]));
    };
    if (n.kind === K.PrefixUnaryExpression || n.kind === K.PostfixUnaryExpression) out.push(K[n.operator]);
    if (ts.isPropertyAccessExpression(n)) { visit(n.expression); if (n.questionDotToken) out.push("?."); key(n.name); return; }
    if (ts.isQualifiedName(n)) { visit(n.left); key(n.right); return; }
    if (ts.isShorthandPropertyAssignment(n)) {
      out.length -= 1; out.push("(PropertyAssignment"); key(n.name); out.push(reference(n.name.text)); return;
    }
    if (ts.isBindingElement(n)) {
      if (n.dotDotDotToken) out.push("...");
      else if (ts.isObjectBindingPattern(n.parent)) key(n.propertyName ?? n.name);
      visit(n.name);
      if (n.initializer) visit(n.initializer);
      return;
    }
    if (ts.isPropertyAssignment(n) || ts.isClassElement(n) || ts.isTypeElement(n) || ts.isEnumMember(n)
      || ts.isJsxAttribute(n) || (ts.isMethodDeclaration(n))) return named(key);
    if (ts.isParameter(n) || ts.isVariableDeclaration(n) || ts.isFunctionDeclaration(n) || ts.isClassDeclaration(n)
      || ts.isInterfaceDeclaration(n) || ts.isTypeAliasDeclaration(n) || ts.isEnumDeclaration(n)
      || ts.isFunctionExpression(n) || ts.isClassExpression(n)) return named(visit);
    if (ts.isLabeledStatement(n)) { out.push(n.label.text); visit(n.statement); return; }
    if (ts.isMetaProperty(n)) { out.push(n.name.text); return; }
    if (ts.isJsxOpeningElement(n) || ts.isJsxSelfClosingElement(n)) {
      const intrinsic = ts.isIdentifier(n.tagName) && /^[a-z]/.test(n.tagName.text);
      if (intrinsic) out.push(n.tagName.text); else visit(n.tagName);
      return visit(n.attributes);
    }
    if (ts.isJsxClosingElement(n)) return;
    children(n);
  }

  visit(root);
  return out.join(" ");
}
