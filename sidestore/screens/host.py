"""A made-up host for the simulator. Every name and number is invented."""
import datetime, http.server, json, os, ssl, sys

rows = [("0001", "範例台灣50", 2500, 172.1, 207.4, 0), ("0002", "示範高股息優質龍頭成長", 11000, 25.2, 28.05, 0), ("0003", "示範金控", 9000, 25.86, 24.7, 3),
        ("0004", "範例電子", 1000, 104.3, 110.5, 0), ("0005", "範例水泥", 1500, 33.1, 34.6, 0), ("0006", "示範電信", 300, 125.5, 128.0, 0),
        ("0007", "範例紡織", 400, 42.05, 41.2, 2), ("0008", "示範食品", 200, 78.0, 79.8, 0), ("0009", "範例航運", 1, 1069.0, 1066.3, 0)]
def holding(code, name, shares, avg, price, level):
    cost, value = round(shares * avg), round(shares * price)
    return dict(code=code, name=name, shares=shares, avg=avg, cost=cost, price=price, px_src="live", value=value, sell_est=0, unreal_net=value - cost, div=1200,
                weight=round(value / 12345.6, 1), ma20=price * .98, ma60=price * 1.03, vs_ma60=-3.0, chg20=1.2, vol20=1,
                warns=[dict(t="跌破季線", lv=level)] if level else [], yv=dict(dy=4.8, pe=11.2, pe_pct=35))
held = [holding(*row) for row in rows]
cost = sum(row["cost"] for row in held)
today = datetime.date.today()
taipei = datetime.datetime.now(datetime.timezone(datetime.timedelta(hours=8))).strftime("%Y-%m-%d")
days = [today - datetime.timedelta(days=n) for n in range(60, 0, -1)]
days = [day for day in days if day.weekday() < 5]
def cross(k, d, up, price, now): return dict(k0=k, d0=d, up=up, cross=price, p=now, auto="auto", next=False, above=True if up else False)
fund = lambda code, name: dict(code=code, name=name, base_target=6000, base_spent=4200, reserve=1800, shares=120, invested=24000, pnl=1500, ret=6.2)
answers = {
    "/api/holdings": dict(rows=held, summary=dict(invested=cost, value=1234560, sell_est=0, unreal_net=1234560 - cost, div=10800, n_no_px=0),
        risks=["單一持股超過 40%"], quote=dict(data_time="10:21:05", phase="盤中", phase_code="open", age_sec=3), sync=dict(at="12/29 14:40", msg="9 檔一致"), fee_disc=0.6,
        kdt=dict(enabled=True, per=[dict(code="0003", name="示範金控", n=4, win=4, pnl=12000, open=-10470)],
            fund=dict(invested=320000, avg_left=650000, unheld_first=200000, max_unit=60000, n_pos=4, left=[]),
            year=dict(year="2026", n=12, win=11, pnl=45600, months=[dict(m="2026-11", pnl=15600), dict(m="2026-12", pnl=30000)]), drift=[],
            plan=dict(rows=[dict(code="0003", name="示範金控", state="auto", rule="kd_tp", half=2.5, amount=60000)], levels=[7, 10, 15], avg_w=[1.5, 2, 3], tp=4))),
    "/api/holdings/history": dict(rows=[dict(d=str(day), value=1100000 + n * 3000 + n % 4 * 9000, profit=20000 + n * 2500, profit_div=30000 + n * 2500, cost=cost) for n, day in enumerate(days)]),
    "/api/swing": dict(items=[
            dict(code="0004", name="範例電子", ok=False, status="觀望", price=110.5, chg=.4, kdx=cross(22, 25, False, 112.3, 110.5)),
            dict(code="0006", name="示範電信", ok=True, status="區間內", price=128, chg=1, buy=120, sell=132, stop=116, kdx=cross(75, 70, True, 126.9, 128.0))],
        kdt=dict(cfg=dict(tp=4, half=0, half_by={"0006": 2.5}, avg_levels=[7, 10, 15], enabled=True, amount=60000), orders=[], halt=None,
            notes=[dict(t="2026-12-30 10:01", msg="示範紀錄")],
            pos=[dict(code="0003", name="示範金控", qty=9000, entry=26.18, now=24.7, rule="kd_tp", ret_net=-4.5, unit=60000),
                 dict(code="0004", name="範例電子", qty=500, entry=104.3, now=110.5, rule="kd_hold", ret_net=5.5, unit=60000),
                 dict(code="0006", name="示範電信", qty=300, entry=125.5, now=128.0, rule="kd_tp", ret_net=2.0, unit=60000)])),
    "/api/score": dict(day="2026-12-29", groups=[], months=[], divs=[], kd_all=dict(code="", name="全部", n=12, need=20, win=11, open=2, mine=60000, diff=8600, real=45600, costs=9000, verdict="few"),
        kd=[dict(code="0003", name="示範金控", n=4, need=8, win=4, open=1, mine=2000, diff=-900, real=12000, costs=2400, verdict="few")]),
    "/api/market": dict(regime=dict(state="bull", text="加權指數站上月線"), inflow=[dict(name="金融", n=5, flow=1.2, fgn_pct=1, inv_pct=.2, ret20=2, top=[dict(name="示範金控")])],
        outflow=[dict(name="航運", n=5, flow=-1.1, fgn_pct=-1, inv_pct=-.1, ret20=-3, top=[])], picks=[], last_day="2026-12-29"),
    "/api/autobuy/brief": dict(month=taipei[:7], trading_day=20, enabled=True, live=True, halted=None, month_spent=30000, month_max=60000,
        funds=dict(at="12-30 09:01", available=500000, balance=520000, settlements=[dict(date="2026-12-31", amount=-12000)]), rebal=dict(growth_val_pct=61.2, growth_cost_pct=60, drift=1.2, why="在範圍內"),
        codes=[fund("0001", "範例台灣50"), fund("0002", "示範高股息優質龍頭成長")], fills=[dict(t=taipei + " 09:31", code="0001", qty=10, price=205.0, cost=2051, live=True, why="固定")]),
    "/api/alerts": dict(items=[dict(id="1", code="0003", name="示範金控", rule="低於 24", enabled=True)],
        notify=dict(cfg=dict(daily_cap=10, monthly_cap=180), kind_names={}, bark_on=True, bark_err="", today_sent=2, month_sent=40)),
    "/api/sys": dict(health=dict(ok=True, phase_txt="盤中", uptime_sec=90000), data=dict(items=[]), build=dict(newest="2026-12-29"), log=[]),
    "/api/notify/recent": dict(items=[dict(id=2, at="12/30 10:24", text="示範電信漲 2.5%，先賣一半\n150 股成交在 128.0"), dict(id=1, at="12/29 13:31", text="收盤摘要")], push=True),
}

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?")[0]
        quiet = os.path.exists("/tmp/screens/quiet")
        print("QUIET" if quiet else "     ", datetime.datetime.now().strftime("%H:%M:%S"), path, flush=True)
        body = json.dumps(answers.get(path, dict(error="沒有這一頁"))).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self, *args): pass

if __name__ == "__main__":
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 8443), Handler)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); context.load_cert_chain(sys.argv[1], sys.argv[2])
    server.socket = context.wrap_socket(server.socket, server_side=True)
    server.serve_forever()
