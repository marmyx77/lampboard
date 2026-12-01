import Foundation
import LampBoardCore

/// `POST /r/<address>` on the hooks' port: a call from outside, as it arrives
/// through whatever carries it to this machine's loopback (R08).
public enum RoutineCalls {

    static let prefix = "/r/", longest = 256 * 1024

    /// nil: not a call of ours.
    public static func answer(_ request: HTTPRequest, paths: LampDPaths, now: @escaping () -> Date = Date.init) -> Data? {
        let bare = request.path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        guard bare.hasPrefix(prefix) else { return nil }
        guard request.method == "POST" else { return HTTPRequestParser.response(status: 405, reason: "Method Not Allowed") }
        guard request.body.count <= longest else { return HTTPRequestParser.response(status: 413, reason: "Content Too Large") }
        guard Store.exists(paths) else { return HTTPRequestParser.response(status: 404, reason: "Not Found") }
        let call = WebhookAuth.Call(authorization: request.header("Authorization"), signature: request.header("X-LampBoard-Signature"), hubSignature: request.header("X-Hub-Signature-256"),
                                    firefliesSignature: request.header("X-Hub-Signature"), timestamp: request.header("X-LampBoard-Timestamp"), idempotencyKey: request.header("Idempotency-Key"),
                                    body: request.body)
        let scope = RoutineDesk.KeyScope(rawValue: request.header("X-LampBoard-Idempotency-Scope") ?? "trigger") ?? .trigger
        guard let out = try? RoutineDesk(paths: paths, now: now).call(String(bare.dropFirst(prefix.count)), call, scope: scope,
                                                                    sourceRunToken: request.header(RoutineDesk.sourceRunHeader)) else {
            return HTTPRequestParser.response(status: 500, reason: "Internal Server Error")
        }
        return HTTPRequestParser.response(status: out.status, reason: [200: "OK", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found", 409: "Conflict"][out.status] ?? "Error", body: out.body)
    }
}
