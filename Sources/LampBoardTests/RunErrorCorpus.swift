import Foundation
import LampBoardCore

/// The API errors Claude Code wrote on one real machine in three months: 78
/// records in 5,354 transcripts, 14 texts, 18 forms of their structured fields.
/// Anonymised: the zone is another of the same offset, the ids are left out.
/// `must` was written before any classifier ran, from what a person needs.
enum RunErrorCorpus {

    struct Row {
        let count: Int
        let at: String
        let text: String
        /// The fields as the transcript has them, camel case.
        let fields: [String: Any]
        let must: RunErrorClass
        let resets: String?
        /// The structured fields alone do not say it: the words must.
        let wordsOnly: Bool
    }

    static func row(_ count: Int, _ at: String, _ text: String, _ must: RunErrorClass, resets: String? = nil,
                    wordsOnly: Bool = false, _ fields: [String: Any]) -> Row {
        Row(count: count, at: at, text: text, fields: fields, must: must, resets: resets, wordsOnly: wordsOnly)
    }

    static func window(_ type: String, _ resetsAt: Int) -> [String: Any] {
        ["status": "rejected", "rateLimitType": type, "resetsAt": resetsAt, "isUsingOverage": false, "overageStatus": "rejected",
         "overageDisabledReason": "org_level_disabled", "unifiedRateLimitFallbackAvailable": false]
    }

    static let unreachable = "API Error: Can't reach the API server — check your internet or DNS (ENOTFOUND)"
    static let lost = "API Error: Connection lost mid-response. The response above may be incomplete."
    static let stopped = "API Error: The response stopped arriving. The response above may be incomplete."
    static let silent = "API Error: No response from API (waited 3m, then 10m on the retry). If a proxy or gateway on your network holds responses until they complete, raise API_TIMEOUT_MS or CLAUDE_STREAM_FIRST_BYTE_TIMEOUT_MS to wait longer."
    static let fiveHour = "You've hit your 5-hour limit · resets 9:10pm (Europe/Paris)"
    static let organization = "Your organization has disabled Claude subscription access for Claude Code · Use an Anthropic API key instead, or ask your admin to enable access"
    static let modelLimit = "You've reached your Fable limit. Switch to another model, or manage usage credits at claude.ai/settings/usage?from=cc_cli_limit_message, to continue."

    static let rows: [Row] = [
        row(12, "2026-11-22T11:43:05Z", unreachable, .connection,
            ["error": "server_error", "apiError": "connection_failed", "failedResponseHadNoToolCall": true]),
        row(3, "2026-10-31T11:42:56Z", unreachable, .connection, ["error": "server_error", "apiError": "connection_failed"]),
        row(11, "2026-10-31T08:24:20Z", unreachable, .connection, ["error": "server_error"]),
        row(12, "2026-11-18T15:35:15Z", fiveHour, .quota, resets: "2026-11-18T20:10:00Z",
            ["error": "rate_limit", "apiError": "usage_limit_reached", "apiErrorStatus": 429, "apiErrorType": "rate_limit_error",
             "quotaLimits": window("five_hour", 1_795_032_600), "failedResponseHadNoToolCall": true]),
        row(1, "2026-11-18T15:43:08Z", fiveHour, .quota, resets: "2026-11-18T20:10:00Z",
            ["error": "rate_limit", "apiError": "usage_limit_reached", "apiErrorStatus": 429, "apiErrorType": "rate_limit_error",
             "apiErrorParams": ["rate_limit_info": window("five_hour", 1_795_032_600)]]),
        row(11, "2026-11-18T15:18:17Z", "Fable 5.2 requires usage credits. /model to switch models.", .quotaAction,
            ["error": "rate_limit", "apiError": "model_requires_usage_credits", "apiErrorCode": "credits_required", "apiErrorStatus": 429,
             "apiErrorType": "rate_limit_error",
             "apiErrorParams": ["rate_limit_info": ["status": "rejected", "errorCode": "credits_required", "isUsingOverage": false] as [String: Any]]]),
        row(3, "2026-09-02T15:30:30Z", "You've hit your session limit · resets 7:40pm (Europe/Paris)", .quota, resets: "2026-09-02T17:40:00Z",
            ["error": "rate_limit", "apiErrorStatus": 429, "quotaLimits": window("five_hour", 1_788_370_800)]),
        row(3, "2026-10-12T18:24:49Z", "You've hit your session limit · resets 10:20pm (Europe/Paris)", .quota, resets: "2026-10-12T20:20:00Z",
            ["error": "rate_limit", "apiError": "usage_limit_reached", "apiErrorStatus": 429, "quotaLimits": window("five_hour", 1_791_836_400)]),
        row(1, "2026-09-04T08:17:49Z", "You've hit your session limit · resets 10:50am (Europe/Paris)", .quota, resets: "2026-09-04T08:50:00Z",
            ["error": "rate_limit", "apiErrorStatus": 429, "quotaLimits": window("five_hour", 1_788_511_800)]),
        row(5, "2026-10-18T10:45:41Z", "You've hit your weekly limit · resets Oct 22, 2am (Europe/Paris)", .quota, resets: "2026-10-22T00:00:00Z",
            ["error": "rate_limit", "apiError": "usage_limit_reached", "apiErrorStatus": 429, "quotaLimits": window("seven_day", 1_792_627_200)]),
        row(5, "2026-09-02T09:46:08Z", "Not logged in · Please run /login", .loginRequired, ["error": "authentication_failed"]),
        row(1, "2026-09-22T12:15:04Z", "Failed to authenticate: OAuth session expired and could not be refreshed", .loginRequired,
            ["error": "authentication_failed"]),
        row(2, "2026-11-18T23:35:47Z", lost, .connection,
            ["error": "server_error", "apiError": "connection_failed", "streamCutCause": "stale_connection", "truncatedAfterOutput": true]),
        row(1, "2026-11-18T23:35:47Z", lost, .connection,
            ["error": "server_error", "apiError": "connection_failed", "streamCutCause": "stale_connection"]),
        row(1, "2026-08-28T07:36:37Z", lost, .connection, ["error": "server_error", "truncatedAfterOutput": true]),
        row(2, "2026-11-19T01:13:04Z", stopped, .connection,
            ["error": "server_error", "apiError": "stream_idle_timeout", "streamCutCause": "watchdog"]),
        row(1, "2026-10-15T10:37:33Z", silent, .connection, ["error": "server_error", "apiError": "no_response"]),
        row(2, "2026-09-27T09:50:19Z", organization, .accountAction,
            ["error": "oauth_org_not_allowed", "apiErrorCode": "oauth_not_allowed_for_organization", "apiErrorStatus": 403]),
        // 2.1.259 wrote no limit and no typed kind: rate_limit and 429 are a throttle as much as a limit.
        row(1, "2026-09-03T22:51:36Z", modelLimit, .modelQuota, wordsOnly: true, ["error": "rate_limit", "apiErrorStatus": 429]),
    ]

    /// The transcript's camel-case fields as the stream's records have them.
    static func snake(_ fields: [String: Any]) -> [String: Any] {
        let names = ["apiError": "api_error", "apiErrorCode": "api_error_code", "apiErrorStatus": "api_error_status",
                     "apiErrorType": "api_error_type", "apiErrorParams": "api_error_params"]
        var out: [String: Any] = [:]
        for (key, value) in fields { out[names[key] ?? key] = value }
        return out
    }

    static func json(_ object: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }

    static let opening = #"{"type":"system","subtype":"init","session_id":"s-1","model":"claude-opus-4-5"}"#

    /// What a headless run that meets the row prints: the assistant's record
    /// with the error, then a result that failed. The shape is the schema's of
    /// 2.1.332; it was not captured from a paid run.
    static func stream(_ row: Row, fields: Bool = true, words: Bool = true) -> [String] {
        let text = words ? row.text : "Something went wrong."
        var assistant: [String: Any] = ["type": "assistant", "session_id": "s-1", "parent_tool_use_id": NSNull(),
                                        "message": ["id": "e1", "model": "<synthetic>", "stop_reason": "stop_sequence",
                                                    "content": [["type": "text", "text": text]]] as [String: Any]]
        var result: [String: Any] = ["type": "result", "subtype": "success", "is_error": true, "result": text, "session_id": "s-1"]
        var lines = [opening]
        if fields {
            var said = snake(row.fields)
            // The limit travels in its own event.
            if let limits = said.removeValue(forKey: "quotaLimits") {
                lines.append(json(["type": "rate_limit_event", "rate_limit_info": limits, "session_id": "s-1"]))
            }
            assistant.merge(said) { $1 }
            assistant["is_api_error_message"] = true
            if let status = said["api_error_status"] { result["api_error_status"] = status }
        }
        return lines + [json(assistant), json(result)]
    }
}
