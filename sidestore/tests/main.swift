// swiftc AutoRefreshPolicy.swift FeatureGuard.swift FeatureStore.swift StockHostData.swift StockPagesData.swift StockEdits.swift AppRelease.swift main.swift && ./main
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
    check("weekday daytime in Taipei", interval("2026-12-28T00:00:00Z") == 60 && interval("2026-12-28T15:59:00Z") == 60)
    check("night, weekend and holiday", interval("2026-12-27T23:59:00Z") == 900 && interval("2026-12-26T04:00:00Z") == 900 && interval("2027-01-01T04:00:00Z") == 900)
    func refresh(_ text: String, _ isTrading: Bool = false) -> Int { S.refreshInterval(isTrading: isTrading, trading: 15, at: ISO8601DateFormatter().date(from: text + "+08:00")!) }
    check("refresh: fast while trading", refresh("2027-01-04T10:00:00", true) == 15)
    check("refresh: every minute around it", refresh("2027-01-04T08:00:00") == 60 && refresh("2027-01-04T14:59:00") == 60)
    check("refresh: seldom at night, weekends and holidays", ["2027-01-04T07:59:00", "2027-01-04T15:00:00", "2027-01-02T10:00:00", "2027-01-01T10:00:00", "2027-02-02T10:00:00"].allSatisfy { refresh($0) == 600 })
    check("trading days", !S.isTradingDay(ISO8601DateFormatter().date(from: "2027-02-10T10:00:00+08:00")!) && S.isTradingDay(ISO8601DateFormatter().date(from: "2027-02-11T00:30:00+08:00")!))
}
try testStocks()

func testStockPages() throws {
    typealias S = Stocks
    func read<T: Decodable>(_ type: T.Type, _ json: String) throws -> T { try JSONDecoder().decode(type, from: Data(json.utf8)) }
    func cross(_ json: String) throws -> S.Spread.Cross { try read(S.Spread.Cross.self, json) }

    check("numbers without needless zeros", S.plain(12.50) == "12.5" && S.plain(100) == "100" && S.plain(0.1, digits: 1) == "0.1")
    try check("golden cross: how far", cross(#"{"k0":20.1,"d0":25.0,"up":false,"cross":102,"above":false,"next":false,"p":100}"#).text == "金叉價 102，還差 2%")
    try check("golden cross: reached", cross(#"{"k0":20,"d0":25,"up":false,"cross":99,"above":true,"next":false,"p":100}"#).text == "已站上金叉價 99，收盤守住就金叉")
    try check("golden cross: tomorrow", cross(#"{"k0":20,"d0":25,"up":false,"cross":102,"next":true,"p":100}"#).text == "明天收盤達 102 會金叉（要漲 2%）")
    try check("golden cross: out of reach", cross(#"{"k0":20,"d0":60,"up":false,"cross":null,"p":100}"#).text == "今天收盤再高也不會金叉")
    try check("death cross: tomorrow", cross(#"{"k0":80,"d0":75,"up":true,"cross":95,"next":true,"p":100}"#).text == "明天收盤低於 95 會死叉（再跌 5%）")
    try check("death cross: not possible", cross(#"{"k0":80,"d0":10,"up":true,"cross":0.0,"p":100}"#).text == "今天收盤不會死叉")

    let spread = try read(S.Spread.self, """
    {"items":[
      {"code":"1","name":"遠","ok":false,"status":"x","price":100,"kdx":{"k0":25,"d0":26,"up":false,"cross":110,"p":100,"auto":"auto"}},
      {"code":"2","name":"近","ok":false,"status":"x","price":100,"kdx":{"k0":25,"d0":26,"up":false,"cross":101,"p":100,"auto":"remind"}},
      {"code":"3","name":"不在名單","ok":false,"status":"x","price":100,"kdx":{"k0":25,"d0":26,"up":false,"cross":101,"p":100,"auto":"ref"}},
      {"code":"4","name":"剛重啟","ok":false,"status":"資料讀取中","price":null,"live":false,"yield":null,"kd_fit":false,"kdx":null}],
     "codes":["1"],"_ms":{"items":1},
     "kdt":{"cfg":{"tp":4.0,"half":0,"half_by":{"9998":2.5},"avg_levels":[7,10,15],"other":[1]},"orders":[],"halt":null,"trades":[],
       "pos":[{"code":"9998","name":"甲","qty":1000,"entry":100.0,"entry0":102.0,"now":98.0,"rule":"kd_tp","div_cash":1000.0,"avg_n":1,"avg_done":true,"ret_net":-2.4,"pnl_net":-2400},
              {"code":"9999","name":"乙","qty":10,"entry":50,"rule":"kd_hold"}]}}
    """)
    check("near a golden cross: only listed stocks, within 5%", spread.nearCross.map(\.code) == ["2"])
    let trading = spread.kdt!
    check("next steps count dividends back in", trading.pos[0].nextSteps(trading.cfg, cross: nil)
        == ["停利 103（+5.1%）", "先賣一半 101.5（+3.6%）", "第 2 次攤平 90.8（-7.3%）"])
    let track = trading.pos[0].track(trading.cfg)
    check("track: between buying more and the nearest sale", track?.buy.price == 90.8 && track?.sell.label == "先賣一半" && track?.later.map(\.label) == ["停利"]
        && abs((track?.place ?? 0) - (98 - 90.8) / (101.5 - 90.8)) < 0.001)
    check("track: none without a price or a sale", trading.pos[1].track(trading.cfg) == nil)
    check("next steps without a price", trading.pos[1].nextSteps(trading.cfg, cross: nil) == ["第 1 次攤平 46.5"])

    let market = try read(S.Market.self, """
    {"regime":{"state":"bull","text":"站上月線","evidence":"","br20":null},"sectors":[],"inflow":[{"name":"金融","n":5,"flow":1.2,"fgn_pct":1.0,"inv_pct":null,"ret20":2.0,"top":[{"code":"1","name":"甲","inv10":1}]}],
     "outflow":[],"picks":[],"last_day":"2026-12-25","ddbt":null,
     "watch":{"ok":true,"summary":{"date":"20261225","idx":28000.5,"idx_chg":0.4,"up":600,"down":300,"vix":null,"mc":{"x":1}},"n_ok":1,"n":2,
       "checks":[{"k":"a","name":"數字","rule":"r","ok":true,"val":-12.0,"unit":"%"},{"k":"b","name":"文字","rule":"r","ok":false,"val":"600／300","unit":""},{"k":"c","name":"沒有","rule":"r","ok":false,"val":null,"unit":""}],
       "rows":[{"d":"20261224","idx":27900},{"d":"20261225","idx":null}]}}
    """)
    check("market: a check's value may be a number, a text or nothing", market.watch?.checks?.map(\.value) == ["-12", "600／300", nil])
    check("market: numbers", market.watch?.summary?.up == 600 && market.inflow.first?.top?.first?.name == "甲")
    try check("market: not recorded yet", read(S.Market.self, #"{"regime":{"state":"unknown","text":"還沒有大盤資料"},"inflow":[],"outflow":[],"picks":[],"watch":{"ok":false,"status":{},"rows":[]},"last_day":""}"#).watch?.summary == nil)

    try check("auto-invest is off until it is allowed", read(S.AutoInvest.self, #"{"off":true}"#).summary == nil)
    let auto = try read(S.AutoInvest.self, """
    {"month":"2026-12","trading_day":18,"enabled":true,"live":true,"halted":null,"month_spent":30000,"month_max":60000,
     "funds":{"at":"12-25 09:01:00","available":1000,"balance":2000,"settlements":[{"date":"2026-12-29","amount":-1000}]},
     "rebal":{"growth_val_pct":61.2,"growth_cost_pct":60.0,"drift":1.2,"why":"未達"},
     "codes":[{"code":"00000","name":"甲","monthly":6000,"base_target":4200,"base_spent":2100,"reserve":1800,"shares":10,"invested":270,"pnl":null,"ret":null}],
     "fills":[{"t":"2026-12-24 09:31","code":"00000","qty":10,"price":27.0,"cost":271,"live":true,"why":"固定"}]}
    """).summary
    check("auto-invest", auto?.tradingDay == 18 && auto?.funds.settlements.first?.amount == -1000 && auto?.codes.count == 1 && auto?.fills.first?.why == "固定")
    let fund = try JSONDecoder().decode(S.AutoInvest.Fund.self, from: Data(#"{"code":"0","name":"乙","base_target":0,"base_spent":0,"reserve":0,"shares":0,"invested":0,"pnl":null,"ret":null}"#.utf8))
    check("auto-invest: price per share", auto?.codes.first?.average == 27 && fund.average == nil)
    try check("auto-invest: nothing asked from the broker yet", read(S.AutoInvest.self, #"{"month":null,"trading_day":0,"enabled":false,"live":false,"halted":null,"month_spent":0,"month_max":60000,"funds":{"at":null,"available":null,"balance":null,"settlements":[]},"rebal":{"growth_val_pct":null,"growth_cost_pct":null,"drift":null,"why":null},"codes":[],"fills":[]}"#).summary?.funds.available == nil)

    try check("scorecard is off until it is allowed", read(S.Score.self, #"{"off":true}"#).off == true)
    let score = try read(S.Score.self, """
    {"day":"2026-12-24","groups":[{"name":"定投","n":3,"since":"2026-12-01","mine":100,"bench":150,"diff":-50},
      {"name":"KD 自動單","n":1,"since":"2026-12-02","mine":null,"bench":null,"diff":null}],
     "months":[{"month":"2026-12","amount":5,"amount_dca":6},{"month":"2027-01","amount":0,"amount_dca":0}],
     "divs":[{"name":"甲","code":"00000","ex":"2027-02-17","pay_month":"2027-03","cash":1.5,"src":"去年同季","amount":15}]}
    """)
    check("scorecard", score.groups?.map(\.verdict) == ["輸 0050", "還不能比"] && score.months?.map(\.label) == ["12月", "1月"] && score.divs?.first?.amount == 15)

    let checks = try read(S.Score.self, """
    {"groups":[],"kd_all":null,"kd":[
      {"code":"1","name":"甲","n":3,"need":8,"win":2,"open":1,"mine":5,"bench":1,"diff":4,"since":"2026-12-01","real":80,"costs":20,"verdict":"few"},
      {"code":"2","name":"乙","n":9,"need":8,"win":2,"open":0,"mine":-50,"bench":1,"diff":-51,"since":"2026-12-01","real":-50,"costs":20,"verdict":"stop"},
      {"code":"3","name":"丙","n":9,"need":8,"win":2,"open":1,"mine":null,"bench":null,"diff":null,"since":"2026-12-01","real":0,"costs":0,"verdict":"few"}]}
    """).kd ?? []
    check("KD check", checks.map(\.advice) == ["還差 5 筆", "考慮停", "缺收盤價"] && checks.map(\.costShare) == [20, nil, nil])

    let system = try read(S.System.self, #"{"health":{"ok":true,"why":"","phase_txt":"休市","data_time":"","uptime_sec":7300},"log":[],"data":{"error":"x"},"build":{"version":"1","newest":"2026-12-26 11:31"},"mem":{}}"#)
    check("system", system.uptime == "2 小時" && system.data?.items == nil && system.build?.newest == "2026-12-26 11:31")
    let alerts = try read(S.Alerts.self, #"{"items":[{"id":"a","code":"1","name":"甲","rule":"≤ 10","enabled":true,"value":null}],"types":{},"notify":{"cfg":{"daily_cap":10,"monthly_cap":180,"token":""},"today_sent":1,"month_sent":64}}"#)
    check("alerts", alerts.items.count == 1 && alerts.notify?.cfg.monthly_cap == 180)
    let days = try read(S.AssetDays.self, #"{"rows":[{"d":"2026-12-28","value":995,"profit":-20,"profit_div":-12,"cost":1015}]}"#)
    check("daily assets", days.rows.first?.date == ISO8601DateFormatter().date(from: "2026-12-27T16:00:00Z"))
    try check("the host's own message", read(S.Problem.self, #"{"error":"選股資料還沒好"}"#).error == "選股資料還沒好" && read(S.Problem.self, #"{"rows":[]}"#).error == nil)
}
try testStockPages()

func testStockEdits() throws {
    typealias S = Stocks
    func refused(_ body: () throws -> Void) -> Bool { do { try body(); return false } catch { return error is S.InvalidEntry } }

    let limits = S.Limits(month: 60_000, day: 30_000)
    check("limits: what changes", limits.changes(to: S.Limits(month: 50_000, day: 30_000)).map(\.text) == ["每月上限：60,000 元 → 50,000 元"])
    check("limits: nothing changed", limits.changes(to: limits).isEmpty)
    try S.Limits(month: 200_000, day: 1000).validate()
    check("limits: out of range", refused { try S.Limits(month: 201_000, day: 1000).validate() } && refused { try S.Limits(month: 5, day: 5).validate() })
    check("limits: a day can't exceed the month", refused { try S.Limits(month: 10_000, day: 11_000).validate() })
    check("limits: thousands only", refused { try S.Limits(month: 60_500, day: 1000).validate() })

    let config = try JSONDecoder().decode(S.Spread.Trading.Config.self, from: Data("""
    {"tp":4.0,"half":0,"half_by":{"9998":2.5},"avg_levels":[7],"enabled":true,"amount":50000,"etf":{"006208":100000},"per_amount":{"9998":150000},"force_rule":{"9998":"kd_tp"},"force":["9999"],"exclude":["1"]}
    """.utf8))
    let old = config.setting("9998")
    check("KD: the settings of a stock", old == S.StockSetting(amount: 150_000, rule: "kd_tp", half: 2.5, ignoresBacktest: false))
    check("KD: the defaults", config.setting("9999") == S.StockSetting(amount: 50_000, rule: "auto", half: 0, ignoresBacktest: true) && config.setting("006208").amount == 100_000)
    var new = old
    check("KD: nothing to send", Array((old.patch(to: new, code: "9998")["stock"] as! [String: Any]).keys) == ["code"])
    new.amount = 100_000; new.half = 0
    check("KD: what changes", old.changes(to: new).map(\.text) == ["每份金額：150,000 元 → 100,000 元", "先賣一半：漲 2.5% 先賣一半 → 不先賣"])
    let stock = old.patch(to: new, code: "9998")["stock"] as! [String: Any]
    check("KD: only what changed is sent", Set(stock.keys) == ["code", "amount", "half"] && stock["amount"] as? Int == 100_000 && stock["half"] as? Double == 0)
    try new.validate()
    new.amount = 1_000_000
    check("KD: too much", refused { try new.validate() })
    new.amount = 100_500
    check("KD: thousands only", refused { try new.validate() })

    let alert = try S.alertPatch(code: " 00631l ", kind: "below", value: 10.5, note: "n", once: true)
    check("alert", alert["code"] as? String == "00631L" && alert["value"] as? Double == 10.5 && alert["action"] as? String == "add")
    check("alert: bad code or value", refused { _ = try S.alertPatch(code: "abc", kind: "below", value: 1, note: "", once: true) }
        && refused { _ = try S.alertPatch(code: "9998", kind: "below", value: nil, note: "", once: true) }
        && refused { _ = try S.alertPatch(code: "9998", kind: "drop_day", value: 91, note: "", once: true) })
    try check("alert: a year's average needs no value", S.alertPatch(code: "9998", kind: "cross_ma240", value: nil, note: "", once: false)["value"] as? Double == 0)

    let notice = S.NoticeSetting(kinds: ["big": false, "sys": true], isLimited: true, from: "09:00", to: "13:35", dailyCap: 10, monthlyCap: 180)
    var changed = notice
    check("notices: nothing changed", notice.patch(to: changed).isEmpty)
    changed.kinds["big"] = true; changed.to = "14:00"
    let patch = notice.patch(to: changed)
    check("notices: only what changed is sent", Set(patch.keys) == ["kinds", "send_to"] && patch["kinds"] as? [String: Bool] == ["big": true])

    check("Bark: the phone's key from its address", S.barkDevice(" https://api.day.app/F5u42Bd3HyW8KxkUqo2gRA/Title/Body?sound=x\n") == "F5u42Bd3HyW8KxkUqo2gRA"
        && S.barkDevice("F5u42Bd3HyW8KxkUqo2gRA") == "F5u42Bd3HyW8KxkUqo2gRA")
    check("Bark: any other address is refused", S.barkDevice("https://example.com/F5u42Bd3HyW8KxkUqo2gRA/") == nil && S.barkDevice("http://api.day.app/F5u42Bd3HyW8KxkUqo2gRA/") == nil
        && S.barkDevice("https://api.day.app/") == nil && S.barkDevice("") == nil)
    let secret = S.newBarkSecret()
    check("Bark: a new secret each time", secret.range(of: "^[A-Za-z0-9]{32}$", options: .regularExpression) != nil && secret != S.newBarkSecret())
    try check("Bark: an older host says nothing about pushes", JSONDecoder().decode(S.Notices.self, from: Data(#"{"items":[]}"#.utf8)).push == nil)

    let state = try JSONDecoder().decode(S.AutoState.self, from: Data(#"{"cfg":{"enabled":true,"mode":"live","per_month_max":60000,"per_day_max":30000,"plans":{}},"month":null}"#.utf8))
    check("auto-invest state", state.isLive && state.limits == limits)
}
try testStockEdits()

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

// MARK: If everything fell

func testFalls() throws {
    typealias S = Stocks
    let trading = try JSONDecoder().decode(S.Spread.Trading.self, from: Data("""
    {"cfg":{"avg_levels":[7,10,15]},"orders":[],"halt":null,"pos":[
      {"code":"9998","name":"甲","qty":1000,"entry":100.1,"entry0":102.0,"now":98.0,"div_cash":1000.0,"avg_n":1,"unit":100000,"avg_w":[1.5,2,3],"cost":100100.0},
      {"code":"9999","name":"乙","qty":10,"entry":50},
      {"code":"9997","name":"丙","qty":100,"entry":100.0,"now":80.0,"unit":10000,"cost":10000.0},
      {"code":"9996","name":"賣光","qty":0,"entry":100.0,"unit":10000}]}
    """.utf8))
    let falls = trading.falls
    func row(_ level: Int, _ code: String) -> S.Fall.Row { falls[level].rows.first { $0.code == code }! }
    func near(_ value: Double, _ expected: Double) -> Bool { abs(value - expected) < 0.5 }
    check("fall: one for each level, sold stocks left out", falls.map(\.level) == [7, 10, 15] && falls[0].rows.map(\.code) == ["9998", "9999", "9997"])
    check("fall: a level already used buys nothing", row(0, "9998").buys.isEmpty && near(row(0, "9998").result, -5240))
    check("fall: weights from the position", row(1, "9998").buys == [S.Fall.Buy(level: 10, amount: 200_000)] && near(row(1, "9998").result, -8300))
    check("fall: deeper levels add up", row(2, "9998").amount == 500_000 && near(row(2, "9998").result, -24_633.48))
    check("fall: nothing known about the amount", row(0, "9999").amount == 0 && near(row(0, "9999").result, -35))
    check("fall: already lower counts today's price", row(0, "9997").amount == 10_000 && near(row(0, "9997").result, -2000))
    check("fall: the total", falls[2].amount == 530_000 && near(falls[1].result, row(1, "9998").result + row(1, "9999").result + row(1, "9997").result))

    let auto = try JSONDecoder().decode(S.AutoInvest.self, from: Data("""
    {"month":"2026-12","trading_day":3,"enabled":true,"live":true,"halted":null,"month_spent":4000,"month_max":60000,
     "funds":{"at":"12-29 09:00:00","available":500000,"balance":510000,"settlements":[]},"rebal":{},
     "codes":[{"code":"1","name":"甲","base_target":10000,"base_spent":4000,"reserve":1000,"shares":1,"invested":10},
              {"code":"2","name":"乙","base_target":5000,"base_spent":5200,"reserve":0,"shares":1,"invested":10}],"fills":[]}
    """.utf8)).summary
    check("fall: fixed investing comes first", auto?.stillToInvest == 7000 && auto?.freeForAveraging == 493_000)
}
try testFalls()

// MARK: 首頁

func testHome() throws {
    typealias S = Stocks
    func spread(_ kdt: String, items: String = "[]") throws -> S.Spread {
        try JSONDecoder().decode(S.Spread.self, from: Data("{\"items\":\(items),\"kdt\":\(kdt)}".utf8))
    }
    let items = S.homeItems(try spread("""
    {"cfg":{"tp":4.0,"half_by":{"3":2.5},"avg_levels":[7,10,15]},"halt":"12/30","notes":[],
     "orders":[{"name":"丁","code":"4","side":"buy","qty":10,"price":50.5}],
     "pos":[{"code":"1","name":"甲","qty":100,"entry":100.0,"now":94.0,"rule":"kd_hold"},
            {"code":"2","name":"乙","qty":100,"entry":100.0,"now":98.0,"rule":"kd_tp"},
            {"code":"3","name":"丙","qty":100,"entry":100.0,"now":102.0,"rule":"kd_tp"},
            {"code":"5","name":"戊","qty":100,"entry":100.0,"now":80.0,"rule":"kd_hold"},
            {"code":"6","name":"賣光","qty":0,"entry":100.0,"now":93.0,"rule":"kd_hold"},
            {"code":"7","name":"沒報價","qty":10,"entry":100.0,"rule":"kd_hold"}]}
    """, items: """
    [{"code":"8","name":"己","ok":false,"status":"x","price":100,"kdx":{"k0":25,"d0":26,"up":false,"cross":101,"p":100,"auto":"auto"}}]
    """))
    check("home: trouble and orders first", items.prefix(2).map(\.kind) == [.problem, .order] && items[1].title == "買 丁 委託中")
    check("home: only prices within 2%, nearest first, each stock once", items.dropFirst(2).map(\.title)
        == ["戊 已到加碼價", "丙 再漲 0.5% 賣出", "甲 再跌 1.1% 加碼", "己 快低檔金叉"] && items.last?.detail.hasSuffix("\n只提醒") == true)
    check("home: the price is shown", items[4].detail == "第 1 次攤平 93")
    func death(_ cross: String) throws -> [String] {
        S.homeItems(try spread(#"{"cfg":{"avg_levels":[7]},"orders":[],"pos":[{"code":"1","name":"甲","qty":1,"entry":100,"now":100}]}"#,
                               items: "[{\"code\":\"1\",\"name\":\"甲\",\"ok\":false,\"status\":\"x\",\"kdx\":\(cross)}]")).map(\.title)
    }
    try check("home: already below the death cross", death(#"{"k0":80,"d0":75,"up":true,"cross":102.7,"next":true,"p":100}"#) == ["甲 明天可能死叉賣出"]
        && death(#"{"k0":80,"d0":75,"up":true,"cross":102.7,"next":false,"above":false,"p":100}"#) == ["甲 可能死叉賣出"])
    try check("home: close to the death cross", death(#"{"k0":80,"d0":75,"up":true,"cross":98.5,"p":100}"#) == ["甲 接近死叉價"])
    try check("home: far from it, or K not above 70", death(#"{"k0":80,"d0":75,"up":true,"cross":95,"p":100}"#).isEmpty
        && death(#"{"k0":60,"d0":55,"up":true,"cross":102.7,"p":100}"#).isEmpty)
    try check("home: what happens at a golden cross", [#"{"avg_levels":[7]}"#, #"{"enabled":true}"#, #"{"enabled":false}"#].map { cfg in
        ["auto", "remind"].map { auto in
            S.homeItems(try! spread("{\"cfg\":\(cfg),\"orders\":[],\"pos\":[]}", items: """
            [{"code":"8","name":"己","ok":false,"status":"x","price":100,"kdx":{"k0":25,"d0":26,"up":false,"cross":101,"p":100,"auto":"\(auto)"}}]
            """))[0].detail.hasSuffix("\n會自動買")
        }
    } == [[true, false], [true, false], [false, false]])
    try check("home: a death cross has its own kind", S.homeItems(spread(#"{"cfg":{"avg_levels":[7]},"orders":[],"pos":[{"code":"1","name":"甲","qty":1,"entry":100,"now":100}]}"#,
        items: #"[{"code":"1","name":"甲","ok":false,"status":"x","kdx":{"k0":80,"d0":75,"up":true,"cross":98.5,"p":100}}]"#)).map(\.kind) == [.death])
    try check("home: nothing near", S.homeItems(spread(#"{"cfg":{"avg_levels":[7]},"orders":[],"pos":[{"code":"1","name":"甲","qty":1,"entry":100,"now":100}]}"#)).isEmpty)
    try check("home: no KD on the host", S.homeItems(JSONDecoder().decode(S.Spread.self, from: Data(#"{"items":[]}"#.utf8))).isEmpty)

    let portfolio = try JSONDecoder().decode(S.Portfolio.self, from: Data(#"{"rows":[],"summary":{"value":2000,"invested":1000,"unreal_net":300,"n_no_px":0}}"#.utf8))
    let days = try JSONDecoder().decode(S.AssetDays.self, from: Data("""
    {"rows":[{"d":"2026-12-23","value":1,"profit":100,"profit_div":1,"cost":1000},{"d":"2026-12-24","value":1,"profit":250,"profit_div":1,"cost":900},
             {"d":"2026-12-25","value":1,"profit":250,"profit_div":1,"cost":900},{"d":"2026-12-26","value":1,"profit":250,"profit_div":1,"cost":900},{"d":"2026-12-28","value":1,"profit":280,"profit_div":1,"cost":1000}]}
    """.utf8)).rows
    func change(_ time: String) -> S.DayChange? { S.change(portfolio, days, at: ISO8601DateFormatter().date(from: time + "+08:00")!) }
    check("home: on Tuesday against Monday", change("2026-12-29T10:00:00") == .init(amount: 20, since: "12/28", hasTraded: false))
    check("home: Monday after the close against Thursday, not the holiday or Saturday", change("2026-12-28T20:00:00") == .init(amount: 50, since: "12/24", hasTraded: true))
    check("home: before nine it is still the day before", change("2026-12-29T08:30:00")?.since == "12/24" && change("2026-12-28T08:30:00")?.since == "12/23")
    check("home: on a holiday and the weekend after it, still the last trading day", change("2026-12-25T12:00:00")?.since == "12/23" && change("2026-12-27T12:00:00")?.since == "12/23")
    check("home: nothing to compare with", change("2026-12-23T12:00:00") == nil)

    func invest(_ changes: [String: Any] = [:], amounts: Bool = true, at time: String = "2027-01-04T10:00:00") throws -> S.HomeItem? {
        func fund(_ code: String, _ spent: Int) -> [String: Any] {
            ["code": code, "name": code, "base_target": 6000, "base_spent": spent, "reserve": 0, "shares": 0, "invested": 0]
        }
        var brief: [String: Any] = ["month": "2027-01", "trading_day": 1, "enabled": true, "live": true, "month_spent": 0, "funds": ["settlements": []], "rebal": [String: Any](),
                                    "codes": [fund("甲", 1500), fund("乙", 1500)], "fills": [[String: Any]]()]
        brief.merge(changes) { $1 }
        let answer = try JSONDecoder().decode(S.AutoInvest.self, from: JSONSerialization.data(withJSONObject: brief))
        return S.investItem(answer.summary, showsAmounts: amounts, at: ISO8601DateFormatter().date(from: time + "+08:00")!)
    }
    func fill(_ time: String, isLive: Bool = true) -> [String: Any] { ["t": time, "code": "甲", "qty": 1, "price": 1, "cost": 1, "live": isLive, "why": ""] }
    func codes(_ spent: Int) -> [[String: Any]] { [["code": "甲", "name": "甲", "base_target": 6000, "base_spent": spent, "reserve": 0, "shares": 0, "invested": 0]] }
    try check("invest: what is left", invest() == .init(kind: .invest, title: "本月定投還沒買完", detail: "本月固定 3,000／12,000 元"))
    try check("invest: no amounts while they are covered", invest(amounts: false)?.detail == "本月固定 已買 25%")
    try check("invest: bought today", invest(["fills": [fill("2027-01-04 09:31")]])?.title == "今天定投有成交"
        && invest(["fills": [fill("2026-12-31 09:31"), fill("2027-01-04 09:31", isLive: false)]])?.title == "本月定投還沒買完")
    try check("invest: nothing when it is done, off, or still last month", invest(["codes": codes(5500)]) == nil && invest(["enabled": false]) == nil
        && invest(["month": "2026-12"]) == nil && invest(["month": NSNull()]) == nil && S.investItem(nil, showsAmounts: true, at: Date()) == nil)
    try check("invest: bought today, and that was the last of it", invest(["codes": codes(6000), "fills": [fill("2027-01-04 09:31")]])?.title == "今天定投有成交")
    try check("invest: stopped", invest(["halted": "2027-01-04"])?.kind == .investStopped)
}
try testHome()

// MARK: Location simulation

func testSimulation() {
    let start = Date(timeIntervalSince1970: 1_000_000)
    var watch = SimulationWatch()
    func at(_ seconds: Double, _ state: Int32) -> SimulationWatch.Event? { watch.update(state: state, now: start + seconds) }
    check("simulation: a short gap says nothing", at(0, 1) == nil && at(1, 2) == nil && at(3, 2) == nil && at(4, 1) == nil && at(60, 2) == nil)
    check("simulation: a longer one is told once", at(64, 2) == nil && at(65, 2) == .lost && at(66, 2) == nil && at(600, 3) == nil && watch.isLost)
    check("simulation: and so is its return", at(601, 1) == .recovered && at(602, 1) == nil && !watch.isLost)
    check("simulation: giving up is told at once", at(700, 3) == .lost)
    check("simulation: stopping it settles that", at(701, 0) == .recovered && at(702, 0) == nil)

    check("route: what is left", RouteText.remaining(length: 3103, progress: 0.42, speedKmh: 5) == "剩 1.8 公里・約 22 分")
    check("route: under a kilometre", RouteText.remaining(length: 1000, progress: 0.75, speedKmh: 5) == "剩 250 公尺・約 3 分")
    check("route: over an hour", RouteText.remaining(length: 10_000, progress: 0, speedKmh: 5) == "剩 10.0 公里・約 2 小時 0 分")
    let places = (0..<12).map { SavedPlace(name: "\($0)", latitude: 25 + Double($0) / 100, longitude: 121.5) }
    let recent = places.reduce([SavedPlace]()) { $0.remembering($1) }
    check("places: the ten newest, newest first", recent.map(\.name) == (2..<12).reversed().map(String.init))
    let again = recent.remembering(SavedPlace(name: "5 again", latitude: 25.0501, longitude: 121.5001))
    check("places: used again moves up instead of twice", again.count == 10 && again[0].name == "5 again" && !again.contains { $0.name == "5" })
    check("route: nothing to tell", RouteText.remaining(length: 0, progress: 0, speedKmh: 5) == nil && RouteText.remaining(length: 9, progress: 0, speedKmh: 0) == nil)
}
testSimulation()

// MARK: Houses

func testHouses() {
    var search = HouseSearch()
    search.districts = ["南屯區", "中區"]
    search.maxPrice = 1000
    search.minRooms = 3
    func address(_ site: HouseSite) -> String { site.url(search).absoluteString.removingPercentEncoding! }
    check("houses: rakuya", address(.rakuya) == "https://www.rakuya.com.tw/sell/result?zipcode=400,408&price=~1000&room=3~&sort=21")
    check("houses: hbhousing", address(.hbhousing) == "https://www.hbhousing.com.tw/buyhouse/台中市/400-408/1000-down-price/3_9_room-pattern/shelf_new-sort")
    check("houses: 591", address(.site591) == "https://sale.591.com.tw/?shType=list&regionid=8&section=98,105&price=0$_1000$&pattern=3,4,5")
    check("houses: yungching", address(.yungching) == "https://buy.yungching.com.tw/list/台中市-中區,台中市-南屯區_c/-1000_price/3-_rmp")
    check("houses: sinyi", address(.sinyi) == "https://www.sinyi.com.tw/buy/list/1000-down-price/Taichung-city/400-408-zip")
    search.needsParking = true
    check("houses: parking", address(.rakuya).contains("&other=PF,PM&") && HouseSite.rakuya.leftOut(search).isEmpty && HouseSite.sinyi.leftOut(search) == ["房數", "車位"])
    let all = HouseSearch.districts.flatMap { district in (1...4).map { HouseSearch(districts: [district.name], maxPrice: 3000, minRooms: $0, needsParking: true) } }
    check("houses: every choice gives an address", all.allSatisfy { search in HouseSite.allCases.allSatisfy { $0.url(search).scheme == "https" } })

    var settings = HouseSettings()
    settings.change(search)
    let page = URL(string: "https://sale.591.com.tw/?a=1")!
    settings.startPages["site591"] = page
    settings.change(search)
    check("houses: a start page stays with the same conditions", settings.start(.site591) == page && settings.start(.rakuya) == HouseSite.rakuya.url(search))
    let copy = try? JSONDecoder().decode(HouseSettings.self, from: JSONEncoder().encode(settings))
    check("houses: saved and read again", copy == settings)
    search.maxPrice = 1100
    settings.change(search)
    check("houses: and goes when they change", settings.startPages.isEmpty && settings.search == search)
}
testHouses()

exit(failed == 0 ? 0 : 1)
