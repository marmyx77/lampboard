// compare.mjs <calls.jsonl> <out.json> <answers.jsonl>… [--known known.json | --write-known known.json --why words]: their answer beside ours, call by call, then case by case.
// Each projection says what of theirs is compared, in the words the adapters answer with: what a projection leaves out is not judged.
// known.json: the differences there were at the commit we ported from, each with why. «We now differ» is one that is not there.
import fs from "node:fs";
import { createHash } from "node:crypto";
const date = (o) => o?.__date ?? null;
const none = (o) => (o && typeof o === "object" && "__undefined" in o ? null : o);
// The scheme's word, kept or not before what was masked, is no difference.
const bare = (s) => s.replace(/(authorization\W{0,3})(?:Bearer|Basic) \[MARK\]/gi, "$1[MARK]");
const unmark = (s) => (typeof s === "string" ? bare(s.replaceAll("***REDACTED***", "[MARK]")) : s);
const cents = (o) => (none(o) == null ? null : Math.round(Number(o) * 10_000));
const micro = (o) => (none(o) == null ? null : Math.round(Number(o) * 1e6));
const kind = (o) => (o.kind === "blocked" ? `blocked:${o.notice ?? o.noticeKind}` : o.kind === "cancel_empty" ? `cancel_empty:${o.selfAuthored}` : o.kind);
const said = (c) => c && { source: c.source, expected: c.expected, initiator: c.initiator?.type };
export const THEIRS = {
  redactCommandText: unmark, redactDiagnosticText: unmark, redactSensitiveText: unmark, looksLikeCredentialJwt: (o) => o,
  collectDiagnosticEnvironmentSecrets: (o) => [...o].sort(),
  decideQueuedRunStaleness: (o) => (o.stale ? o.errorCode : "wanted"),
  silenceStartedAt: date, silenceAgeMs: none, classifySilenceLevel: (o) => o, isTerminalIssueStatus: (o) => o, shouldFoldTerminalSource: (o) => o,
  evaluateSuppression: (o) => (o.suppressed ? o.reason : "none"),
  decidePreDrain: kind, decideQueuedCommentAction: kind, decideWakeOutcome: kind, decideReleaseRecovery: kind,
  deriveImmediateRecoveryContextLabels: (o) => o.recoveryReason,
  computeIssueRewakeCooldownMs: (o) => o, isThrottleCandidateIssueRewake: (o) => o,
  evaluateIssueRewakeThrottle: (o) => ({ blocked: o.blocked, streak: o.noProgressStreak, ...(o.blocked ? { cooldown: o.cooldownMs } : {}) }),
  parseProviderQuotaClockReset: date, transition: (o) => o?.phase ?? o, lifecycleVerificationNeedsRetry: (o) => o,
  isClaudeProviderQuotaError: (o) => o, isClaudeTransientUpstreamError: (o) => o, isClaudeModelNotFoundError: (o) => o, isClaudeRefusalResult: (o) => o, isClaudeMaxTurnsResult: (o) => o,
  isClaudeUnknownSessionError: (o) => o, isClaudePoisonedPreviousMessageIdError: (o) => o, isClaudeImageProcessingError: (o) => o, extractClaudeRetryNotBefore: date,
  detectClaudeLoginRequired: (o) => ({ requires: o.requiresLogin, link: o.requiresLogin ? o.loginUrl ?? null : null }),
  parseClaudeStreamJson: (o) => ({ session: o.sessionId, text: (o.summary ?? "").trim(), input: o.usage?.inputTokens ?? 0, cached: o.usage?.cachedInputTokens ?? 0, output: o.usage?.outputTokens ?? 0 }),
  liveRunUsageCostCents: cents, resolveCacheAdjustedCostUsd: micro, resolveLedgerCostStatus: (o) => o,
  priceAnthropicReceipt: (o) => ({ micro: micro(o.cacheAdjustedCostUsd ?? o.costUsdExact ?? o.costUsd), estimated: o.costStatus === "estimated" }),
  isZombieRun: (o) => o, filterZombieCoalesceTarget: (o) => none(o)?.id ?? null, shouldDeferFollowupWakeForSameIssue: (o) => o, shouldQueueFollowupForRunningIssueWake: (o) => o,
  requestedRunCancellation: said, controllerLeaseLossCancellation: said, isUnexpectedRunCancellation: (o) => o, cancellationResultJson: (o) => said(o?.cancellation) ?? null,
  normalizeClaudeLoginUrl: none, buildClaudeLoginRequiredHint: (o) => o,
  isPersonRequestedRun: (o) => o, hasQueuedRunAged: (o) => o, orderQueuedRunsForDispatch: (o) => o.map((r) => r.id ?? r),
  assertHarnessTestPassed: (o, threw) => (threw ? o.code : "passed"),
  parseFrontmatterMarkdown: (o) => ({ has: o.hasFrontmatter ?? null, body: o.body, fields: o.frontmatter }),
  buildCodexExecArgs: (o) => ({ args: o.args, model: o.model, fast: o.fastModeApplied }),
  parseCodexJsonl: (o) => ({ session: o.sessionId, summary: o.summary, error: o.errorMessage, sawEvent: o.sawProtocolEvent, terminal: o.sawProtocolTerminalEvent, reported: o.usageReported, complete: o.usageComplete, input: o.usage.inputTokens, cached: o.usage.cachedInputTokens, output: o.usage.outputTokens }),
  isCodexHarnessCrash: (o) => o, isCodexUnknownSessionError: (o) => o, classifyCodexAuthRefreshFailure: none, extractCodexRetryNotBefore: date, isCodexTransientUpstreamError: (o) => o, isCodexProviderQuotaError: (o) => o,
  parseClaudeModelId: none, sortClaudeModels: (o) => o.map((m) => m.id),
  extractRoutineVariableNames: (o) => o, isBuiltinRoutineVariable: (o) => o, isValidRoutineVariableName: (o) => o, isRoutineDateVariableName: (o) => o, isValidRoutineDateString: (o) => o, interpolateRoutineTemplate: none,
  syncRoutineVariablesWithTemplate: (o) => o.map((v) => ({ name: v.name, type: v.type, required: v.required })),
  parseCron: (o, threw) => !threw, validateCron: (o) => o == null, nextCronTickInTimeZone: (o, threw) => (threw ? "refused" : date(o)), nextCronTickFromExpression: (o, threw) => (threw ? "refused" : date(o)),
  matchSafeQuestionValidationPattern: (o) => o,
};
const stable = (x) => (Array.isArray(x) ? x.map(stable) : x && typeof x === "object" ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, stable(x[k])])) : x ?? null);
const sha = (x) => createHash("sha1").update(JSON.stringify(stable(x))).digest("hex").slice(0, 12);
export const knownKey = (r) => `${r.fn} ${sha(r.args)} ${sha(r.theirs)}`;
export function compare(calls, answers, known = {}) {
  return calls.map((c, i) => {
    const name = c.fn.split("#")[1], base = { i, fn: c.fn, file: c.file, test: c.test, args: c.args }, p = THEIRS[name], a = answers.get(i);
    if (!p || !a) return { ...base, says: "no adapter" };
    if ("skip" in a) return { ...base, says: "not ours to answer", why: a.skip };
    if (c.threw && p.length < 2) return { ...base, says: "not ours to answer", why: "theirs threw" };
    const theirs = stable(p(c.threw ?? c.out, Boolean(c.threw))), ours = stable(typeof a.out === "string" ? bare(a.out) : a.out);
    const says = JSON.stringify(theirs) === JSON.stringify(ours) ? "same" : knownKey({ ...base, theirs }) in known ? "differed already" : "differs";
    return { ...base, says, theirs, ours };
  });
}
if (process.argv[1]?.endsWith("compare.mjs")) {
  const take = (n) => { const i = process.argv.indexOf(`--${n}`); return i < 0 ? null : process.argv.splice(i, 2)[1]; };
  const knownAt = take("known"), writeAt = take("write-known"), why = take("why");
  const [, , callsAt, out, ...answersAt] = process.argv;
  const read = (f) => fs.readFileSync(f, "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l));
  const answers = new Map(answersAt.flatMap(read).map((a) => [a.i, a]));
  const known = knownAt ? JSON.parse(fs.readFileSync(knownAt, "utf8")) : {};
  const all = compare(read(callsAt), answers, known), count = {};
  if (writeAt) {
    const before = fs.existsSync(writeAt) ? JSON.parse(fs.readFileSync(writeAt, "utf8")) : {};
    const now = Object.fromEntries(all.filter((r) => r.says === "differs").map((r) => [knownKey(r), before[knownKey(r)] ?? why ?? "not decided"]));
    fs.writeFileSync(writeAt, JSON.stringify(Object.fromEntries(Object.entries(now).sort()), null, 1) + "\n");
  }
  for (const r of all) ((count[r.fn.split("/").pop()] ??= {})[r.says] ??= 0, count[r.fn.split("/").pop()][r.says]++);
  for (const [k, v] of Object.entries(count).sort()) console.log(k, JSON.stringify(v));
  fs.writeFileSync(out, JSON.stringify(all));
}
