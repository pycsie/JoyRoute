// swiftc AutoRefreshPolicy.swift main.swift && ./main
import Foundation

typealias P = AutoRefreshPolicy
let now = Date(timeIntervalSince1970: 1_800_000_000)
func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
var failed = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", name); if !ok { failed += 1 } }
func decide(_ oldest: Double?, _ newest: Double? = nil, signIn: String? = "A", _ state: P.State = .init()) -> P.Decision {
    P.decide(now: now, oldestRefresh: oldest.map(ago), newestRefresh: (newest ?? oldest).map(ago), signIn: signIn, state: state)
}

check("no apps", decide(nil) == .notDue)
check("refreshed 23 h ago", decide(23) == .notDue)
check("refreshed 25 h ago", decide(25) == .refresh)
check("one app is old, another is fresh", decide(25, 1) == .refresh)
check("we refreshed 2 h ago though the profile date is old", decide(100, 100, .init(lastSuccess: ago(2))) == .notDue)
check("clock was ahead", decide(25, 25, .init(lastSuccess: ago(-48))) == .refresh)
check("signed out", decide(25, signIn: nil) == .needsSignIn)
check("signed out but not due", decide(1, signIn: nil) == .notDue)

let rejected = P.state(.init(), after: .signIn, at: ago(5), signIn: "A")
check("rejected sign-in stays paused", decide(30, 30, rejected) == .needsSignIn)
check("a new sign-in resumes", decide(30, 30, signIn: "B", rejected) == .refresh)
check("a later manual refresh resumes", decide(30, 2, rejected) == .refresh)

let other = P.state(.init(), after: .other, at: ago(0.5), signIn: "A")
check("wait after a failure", decide(30, 30, other) == .waitAfterFailure)
check("retry an hour after a failure", decide(30, 30, P.state(.init(), after: .other, at: ago(1.1), signIn: "A")) == .refresh)
check("a local failure can be retried at once", decide(30, 30, P.state(.init(), after: .local, at: now, signIn: "A")) == .refresh)
check("success clears old failures", P.state(rejected, afterSuccessAt: now) == P.State(lastSuccess: now))

check("1100 is a sign-in failure", P.isSignInFailure(description: "Your session has expired. Please log in. (1100)"))
check("503 is not", !P.isSignInFailure(description: "Apple Developer Portal is temporarily unavailable (503)"))

exit(failed == 0 ? 0 : 1)
