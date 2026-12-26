// swiftc AutoRefreshPolicy.swift FeatureGuard.swift FeatureStore.swift StockHostData.swift AppRelease.swift main.swift && ./main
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

    let address = S.Address(" https://Name.example.com/holdings?token=abc-1&x=2\n")
    check("a pasted address is read", address?.base == "https://name.example.com" && address?.token == "abc-1")
    check("it comes back the same after saving", address != nil && S.Address(address!.text) == address)
    check("a token with special characters survives", S.Address("https://a.example.com/?token=a%2Bb%26c").flatMap { S.Address($0.text) }?.token == "a+b&c")
    check("no token", S.Address("https://name.example.com/") == nil && S.Address("https://name.example.com/?token=") == nil)
    check("not encrypted", S.Address("http://name.example.com/?token=abc") == nil)
    check("not an address", S.Address("abc") == nil && S.Address("") == nil)
    let request = address?.request("/api/holdings")
    check("the token is in a header, not in the address", request?.url?.absoluteString == "https://name.example.com/api/holdings"
        && request?.value(forHTTPHeaderField: "X-Access-Token") == "abc-1")

    // Made-up numbers in the shape that the host answers.
    func portfolio(missing: Int = 0, kdt: String = "null") throws -> S.Portfolio {
        try JSONDecoder().decode(S.Portfolio.self, from: Data("""
        {"rows":[
          {"code":"9998","name":"甲","shares":1000.0,"avg":100.5,"cost":100500,"price":110.0,"px_src":"live","px_date":null,"value":110000.0,
           "sell_est":400,"unreal_net":9100,"div":1500,"weight":100.0,"ma20":null,"vs_ma60":-3.2,"extra":{"a":1},
           "warns":[{"k":"gc","t":"好消息","lv":0},{"k":"ma60","t":"跌破季線","lv":2}],"yv":{"dy":4.1,"pe":null,"pe_pct":12}},
          {"code":"9999","name":"乙","shares":5,"avg":10,"cost":50,"price":null,"px_src":"none","value":null,"unreal_net":null,"div":0,"warns":[],"yv":null}],
         "summary":{"n":2,"value":110000,"invested":100550,"n_no_px":\(missing),"unreal_net":9100,"sell_est":400,"div":1500},
         "risks":["集中"],"updated":"2026-12-26 10:00:00","quote":{"data_time":"10:00:00","phase":"盤中","phase_code":"open","age_sec":3},
         "sync":{"day":null,"at":null,"msg":"尚未同步"},"kdt":\(kdt)}
        """.utf8))
    }
    let all = try portfolio()
    check("market value is after fee and tax", all.marketValue == 109_600)
    check("profit without and with dividends", all.profit == 9100 && all.profitWithDividends == 10_600)
    check("a row's profit", all.rows[0].profit == 9100 && all.rows[0].profitWithDividends == 10_600)
    check("good news is not a warning", all.rows[0].alerts == ["跌破季線"])
    check("a row without a price", all.rows[1].profit == nil && all.rows[1].profitWithDividends == nil)
    check("trading hours come from the host", all.isTrading)
    let partial = try portfolio(missing: 1)
    check("no totals while a price is missing", partial.marketValue == nil && partial.profit == nil && partial.profitWithDividends == nil)

    let kd = try portfolio(kdt: """
        {"enabled":true,"stats":{"n":3,"win":66.7,"pnl":1200,"avg":1.1},
         "per":[{"code":"9998","name":"甲","n":2,"win":1,"pnl":1000,"open":-300},{"code":"9999","name":"乙","n":1,"win":1,"pnl":200}],
         "fund":{"invested":50000,"avg_left":120000,"worst_held":170000,"left":[{"code":"9998","name":"甲","n":2,"amt":120000}],"n_pos":1,"unheld_first":75000,"max_unit":100000,"n_auto":2},
         "year":{"year":"2026","n":3,"win":2,"pnl":1200,"months":[{"m":"2026-12","pnl":1200}],"per":[]},
         "drift":[{"code":"9998","name":"甲","rule":"kd_tp","dd":-2.5,"mae":-15.0,"held":4,"max_days":60,"n":2,"win":50,"bt_win":80,"flags":["win"]}],
         "plan":{"rows":[{"code":"9998","name":"甲","state":"auto","rule":"kd_tp","half":2.5,"amount":50000,"bt":null}],"levels":[7,10,15],"avg_w":[1.5,2,3],"tp":4.0}}
        """).kd
    check("KD: closed and open together", kd?.per.map(\.total) == [700, 200])
    check("KD: every part is read", kd?.year?.months.count == 1 && kd?.fund?.left.count == 1 && kd?.drift?.first?.flags == ["win"])
    check("KD: units after averaging down", kd?.plan?.maxUnits == 7.5)
    let changed = try portfolio(kdt: "{\"enabled\":true,\"per\":[],\"fund\":{\"new\":1}}")
    check("one changed part leaves the rest", changed.kd != nil && changed.kd?.fund == nil && changed.rows.count == 2)

    let notices = try JSONDecoder().decode(S.Notices.self, from: Data("""
        {"items":[{"id":1798250000002,"at":"12/26 10:00","text":"b"},{"id":1798250000001,"at":"12/26 09:59","text":"a"}]}
        """.utf8)).items
    var result = S.newNotices(notices, after: nil)
    check("old notices are not announced the first time", result.announce.isEmpty && result.last == 1_798_250_000_002)
    result = S.newNotices(notices, after: 1_798_250_000_001)
    check("only newer ones are announced", result.announce.map(\.text) == ["b"] && result.last == 1_798_250_000_002)
    check("in the order they were sent", S.newNotices(notices, after: 0).announce.map(\.text) == ["a", "b"])
    check("an empty list keeps the place", S.newNotices([], after: 5).last == 5 && S.newNotices([], after: nil).last == 0)

    func interval(_ text: String) -> TimeInterval { S.pollInterval(at: ISO8601DateFormatter().date(from: text)!) }
    check("weekday daytime in Taipei", interval("2026-12-25T00:00:00Z") == 60 && interval("2026-12-25T15:59:00Z") == 60)
    check("night and weekend", interval("2026-12-24T23:59:00Z") == 900 && interval("2026-12-26T04:00:00Z") == 900)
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
