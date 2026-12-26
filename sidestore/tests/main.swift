// swiftc AutoRefreshPolicy.swift FeatureGuard.swift FeatureStore.swift main.swift && ./main
import Foundation

typealias P = AutoRefreshPolicy
let now = Date(timeIntervalSince1970: 1_800_000_000)
func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
var failed = 0
func check(_ name: String, _ test: @autoclosure () throws -> Bool) rethrows { let ok = try test(); print(ok ? "ok   " : "FAIL ", name); if !ok { failed += 1 } }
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

// MARK: FeatureGuard

let suite = "feature-guard-tests-\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
func launch() -> FeatureGuard { FeatureGuard(defaults: defaults) }

check("nothing to recover on a clean launch", launch().recoverFromLastLaunch() == nil)
check("features start enabled", launch().status(of: "stocks") == .enabled)

launch().enter("stocks")
var g = launch()
check("a crash names the feature", g.recoverFromLastLaunch() == "stocks")
check("the crashed feature is off", g.status(of: "stocks") == .disabledAfterCrash)
check("other features stay on", g.status(of: "house") == .enabled)
check("a crash is counted once", launch().recoverFromLastLaunch() == nil)
g.setEnabled(true, for: "stocks")
check("it can be switched on again", launch().status(of: "stocks") == .enabled)

g.enter("house"); g.leave("house")
check("closing a feature is not a crash", launch().recoverFromLastLaunch() == nil)
g.enter("house"); g.leave("stocks")
check("leaving another feature changes nothing", launch().recoverFromLastLaunch() == "house")
g.setEnabled(false, for: "jobs")
check("switched off by hand", launch().status(of: "jobs") == .disabledByUser)
defaults.removePersistentDomain(forName: suite)

// MARK: FeatureStore

let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
let stocks = FeatureStore(id: "stocks", root: root), house = FeatureStore(id: "house", root: root)
try check("nothing saved yet", try stocks.load([String].self, from: "list") == nil)
try stocks.save(["2903"], to: "list")
try house.save(["南區"], to: "list")
try check("saved data comes back", try stocks.load([String].self, from: "list") == ["2903"])
let broken = Data("{oops".utf8)
try broken.write(to: stocks.directory.appendingPathComponent("list.json"))
var savedAs: String?
do { _ = try stocks.load([String].self, from: "list") } catch FeatureStore.StoreError.damaged(let name) { savedAs = name }
check("damaged data is reported", savedAs != nil)
check("damaged data is kept", savedAs.map { (try? Data(contentsOf: stocks.directory.appendingPathComponent($0))) == broken } ?? false)
try check("the feature starts over", try stocks.load([String].self, from: "list") == nil)
try check("the other feature is untouched", try house.load([String].self, from: "list") == ["南區"])
try FileManager.default.removeItem(at: root)

exit(failed == 0 ? 0 : 1)
