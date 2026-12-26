// swiftc AutoRefreshPolicy.swift FeatureGuard.swift FeatureStore.swift StockLedger.swift AppRelease.swift main.swift && ./main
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

// MARK: Stocks

func testStocks() throws {
    typealias S = Stocks
    let d = { (text: String) in S.decimal(text)! }
    func trade(_ action: S.Trade.Action, _ day: String, _ shares: Int = 0, _ price: String = "0", fee: String = "0", tax: String = "0", cash: String = "0") -> S.Trade {
        S.Trade(action: action, day: day, shares: shares, price: d(price), fee: d(fee), tax: d(tax), cash: d(cash))
    }
    func holding(_ trades: [S.Trade], kind: S.Kind = .stock) -> S.Holding {
        S.Holding(symbol: "9999", name: "測試", kind: kind, bucket: .short, trades: trades)
    }
    func fails(_ expected: S.LedgerError, _ body: () throws -> Void) -> Bool {
        do { try body(); return false } catch { return error as? S.LedgerError == expected }
    }

    let full = S.Fees(), cheap = S.Fees(discount: d("2.8"), minimum: d("1"))
    check("fee on 1,000,000 is 1425", full.fee(amount: 1_000_000) == 1425)
    check("2.8 折 on 1,000,000 is 399", cheap.fee(amount: 1_000_000) == 399)
    check("minimum fee", full.fee(amount: 1000) == 20 && cheap.fee(amount: 100) == 1)
    check("fees round down", full.fee(amount: 21_000) == 29)
    check("stock tax 0.3%", full.tax(amount: 100_000, kind: .stock) == 300)
    check("ETF tax 0.1%", full.tax(amount: 100_000, kind: .etf) == 100)
    check("tax rounds down", full.tax(amount: d("22350"), kind: .stock) == 67)

    let deal = holding([
        trade(.buy, "2026-01-05", 1000, "20", fee: "28"),
        trade(.buy, "2026-01-06", 1000, "22", fee: "31"),
        trade(.sell, "2026-01-07", 1000, "23", fee: "32", tax: "69"),
        trade(.dividend, "2026-02-01", cash: "500"),
    ])
    var p = try deal.position()
    check("average cost with fees", p.averageCost == d("21.0295") && p.shares == 1000)
    check("realized after fees and tax", p.realized == d("1869.5"))
    check("remaining cost", p.cost == d("21029.5"))
    check("dividends are separate", p.dividends == 500)

    p = try holding([trade(.buy, "2026-01-05", 3, "10", fee: "0"), trade(.sell, "2026-01-06", 1, "10"), trade(.sell, "2026-01-07", 2, "10")]).position()
    check("nothing left after selling all", p == S.Position())

    p = try holding([trade(.buy, "2026-01-05", 1000, "200", fee: "285"), trade(.bonus, "2026-03-01", 21_000)]).position()
    check("a split keeps the cost", p.shares == 22_000 && p.cost == 200_285)

    let late = holding([trade(.sell, "2026-01-07", 500, "23"), trade(.buy, "2026-01-05", 1000, "20")])
    try check("trades count by day, not by entry", try late.position().shares == 500)
    check("can't sell more than held", fails(.notEnoughShares(day: "2026-01-04")) {
        _ = try holding([trade(.buy, "2026-01-05", 1000, "20"), trade(.sell, "2026-01-04", 1, "20")]).position()
    })
    check("a trade without shares is refused", fails(.invalidTrade) { _ = try holding([trade(.buy, "2026-01-05", 0, "20")]).position() })

    var watch = deal
    p = try watch.position()
    check("no price, no market value", watch.marketValue(p, fees: full) == nil && watch.signal(p) == nil)
    watch.lastPrice = d("21"); watch.buyBelow = d("21"); watch.sellAbove = d("23")
    check("market value is after fee and tax", watch.marketValue(p, fees: full) == 21_000 - 29 - 63)
    check("buy signal at the limit", watch.signal(p) == .buy)
    watch.lastPrice = d("23")
    check("sell signal at the limit", watch.signal(p) == .sell)
    check("no sell signal without shares", watch.signal(S.Position()) == nil)

    var other = holding([trade(.buy, "2026-01-05", 1000, "50")]); other.bucket = .long
    var ledger = S.Ledger(fees: cheap, holdings: [watch, other])
    try ledger.validate()
    check("the buckets are separate", ledger.summary(.short).cost == d("21029.5") && ledger.summary(.long).cost == 50_000)
    let all = ledger.summary(nil)
    check("a missing price is left out", all.withoutPrice == 1 && all.pricedCost == d("21029.5") && all.cost == d("71029.5"))

    ledger.holdings[0].buyBelow = d("21.35")
    let copy = try S.Ledger.decode(JSONEncoder().encode(ledger))
    check("a backup comes back exactly", copy == ledger && copy.holdings[0].buyBelow == d("21.35"))
    var twice = ledger; twice.holdings[1].bucket = .short
    check("the same stock twice in one bucket is refused", fails(.duplicate) { try twice.validate() })
    var newer = ledger; newer.version = 2
    check("a newer backup is refused", fails(.unsupportedVersion) { _ = try S.Ledger.decode(JSONEncoder().encode(newer)) })
    check("numbers", S.decimal("1,234.5") == d("1234.5") && S.decimal("12abc") == nil && S.decimal("") == nil && S.decimal("1.2.3") == nil)
}
try testStocks()

// MARK: AppRelease

func testReleases() {
    let hash = String(repeating: "ab", count: 32)
    func json(tag: String = "aio-7", name: String = "AllInOne.ipa", digest: String = "\"sha256:\(String(repeating: "ab", count: 32))\"",
              url: String = "https://github.com/pycsie/JoyRoute/releases/download/aio-7/AllInOne.ipa") -> Data {
        Data("""
        {"tag_name":"\(tag)","body":"notes\\n","assets":[{"name":"other.txt","size":1,"digest":null,"browser_download_url":"x"},
        {"name":"\(name)","size":123,"digest":\(digest),"browser_download_url":"\(url)"}]}
        """.utf8)
    }
    let release = try? AppRelease(json: json())
    check("a release is read", release?.build == 7 && release?.notes == "notes" && release?.size == 123 && release?.sha256 == hash)
    check("another kind of tag is refused", (try? AppRelease(json: json(tag: "v1.2"))) == nil)
    check("no app file", (try? AppRelease(json: json(name: "JoyRoute.ipa"))) == nil)
    check("no checksum", (try? AppRelease(json: json(digest: "null"))) == nil)
    check("a file from elsewhere is refused", (try? AppRelease(json: json(url: "https://example.com/AllInOne.ipa"))) == nil)
    check("not JSON", (try? AppRelease(json: Data("<html>".utf8))) == nil)
}
testReleases()

exit(failed == 0 ? 0 : 1)
