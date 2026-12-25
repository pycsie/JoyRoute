//! 移動引擎：純計算，不碰網路，方便單元測試。

const EARTH_R: f64 = 6_371_008.8;
pub const MAX_SPEED: f64 = 100.0; // m/s

pub type Pt = (f64, f64); // (緯度, 經度)

pub fn valid(p: Pt) -> bool {
    p.0.is_finite() && p.1.is_finite() && p.0.abs() <= 90.0 && p.1.abs() <= 180.0
}

pub fn distance(a: Pt, b: Pt) -> f64 {
    let (la, lb) = (a.0.to_radians(), b.0.to_radians());
    let dla = lb - la;
    let dlo = (b.1 - a.1).to_radians();
    let h = (dla / 2.0).sin().powi(2) + la.cos() * lb.cos() * (dlo / 2.0).sin().powi(2);
    2.0 * EARTH_R * h.sqrt().min(1.0).asin()
}

/// 從 a 往方位角（度，北為 0、順時針）走 dist 公尺。
pub fn offset(a: Pt, bearing: f64, dist: f64) -> Pt {
    let (lat, lon) = (a.0.to_radians(), a.1.to_radians());
    let (b, d) = (bearing.to_radians(), dist / EARTH_R);
    let lat2 = (lat.sin() * d.cos() + lat.cos() * d.sin() * b.cos()).clamp(-1.0, 1.0).asin();
    let lon2 = lon + (b.sin() * d.sin() * lat.cos()).atan2(d.cos() - lat.sin() * lat2.sin());
    (lat2.to_degrees(), wrap(lon2.to_degrees()))
}

fn wrap(lon: f64) -> f64 {
    (lon + 540.0).rem_euclid(360.0) - 180.0
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Repeat {
    Once,
    Loop,
    PingPong,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Mode {
    Hold = 0,
    Joystick = 1,
    Route = 2,
}

struct Route {
    pts: Vec<Pt>,
    cum: Vec<f64>,
    at: f64,
    dir: f64,
    repeat: Repeat,
    speed: f64,
    vary: bool,
}

pub struct Engine {
    pos: Pt,
    mode: Mode,
    paused: bool,
    joy: (f64, f64),
    route: Option<Route>,
    clock: f64,
}

impl Engine {
    pub fn new(pos: Pt) -> Self {
        Self { pos, mode: Mode::Hold, paused: false, joy: (0.0, 0.0), route: None, clock: 0.0 }
    }
    pub fn pos(&self) -> Pt {
        self.pos
    }
    pub fn mode(&self) -> Mode {
        self.mode
    }
    pub fn paused(&self) -> bool {
        self.paused
    }
    pub fn progress(&self) -> f64 {
        self.route.as_ref().map_or(0.0, |r| r.at / r.cum[r.cum.len() - 1])
    }

    pub fn teleport(&mut self, p: Pt) {
        self.pos = p;
        self.mode = Mode::Hold;
        self.route = None;
        self.paused = false;
    }

    /// 推搖桿會中斷路線；放開（速度 0）則停在原地。
    pub fn joystick(&mut self, bearing: f64, speed: f64) {
        let speed = if speed.is_finite() { speed.clamp(0.0, MAX_SPEED) } else { 0.0 };
        if speed == 0.0 || !bearing.is_finite() {
            if self.mode == Mode::Joystick {
                self.mode = Mode::Hold;
            }
            return;
        }
        self.route = None;
        self.paused = false;
        self.mode = Mode::Joystick;
        self.joy = (bearing, speed);
    }

    pub fn start_route(&mut self, pts: &[Pt], speed: f64, repeat: Repeat, vary: bool) -> bool {
        let mut clean: Vec<Pt> = Vec::with_capacity(pts.len() + 1);
        for &p in pts.iter().filter(|p| valid(**p)) {
            if clean.last().is_none_or(|&l| distance(l, p) > 0.01) {
                clean.push(p);
            }
        }
        // 循環模式：走回起點，而不是瞬移回去。
        if repeat == Repeat::Loop && clean.len() > 1 && distance(clean[0], clean[clean.len() - 1]) > 0.01 {
            clean.push(clean[0]);
        }
        if clean.len() < 2 || !speed.is_finite() || speed <= 0.0 {
            return false;
        }
        let mut cum = vec![0.0];
        for w in clean.windows(2) {
            cum.push(cum[cum.len() - 1] + distance(w[0], w[1]));
        }
        self.pos = clean[0];
        self.route = Some(Route { pts: clean, cum, at: 0.0, dir: 1.0, repeat, speed: speed.min(MAX_SPEED), vary });
        self.mode = Mode::Route;
        self.paused = false;
        true
    }

    pub fn set_paused(&mut self, p: bool) {
        self.paused = p && self.mode == Mode::Route;
    }

    pub fn set_route_speed(&mut self, speed: f64) {
        if let Some(r) = self.route.as_mut()
            && speed.is_finite()
            && speed > 0.0
        {
            r.speed = speed.min(MAX_SPEED);
        }
    }

    /// 前進 dt 秒，回傳新位置。
    pub fn step(&mut self, dt: f64) -> Pt {
        if self.paused {
            return self.pos;
        }
        self.clock += dt;
        match self.mode {
            Mode::Hold => {}
            Mode::Joystick => self.pos = offset(self.pos, self.joy.0, self.joy.1 * dt),
            Mode::Route => {
                let clock = self.clock;
                if let Some(r) = self.route.as_mut() {
                    let done = r.advance(dt, clock);
                    self.pos = r.point();
                    if done {
                        self.mode = Mode::Hold;
                        self.route = None;
                    }
                }
            }
        }
        self.pos
    }
}

impl Route {
    fn advance(&mut self, dt: f64, clock: f64) -> bool {
        // 速度浮動：兩個不同週期的正弦波相加，最多約 ±15%。
        let k = if self.vary { 1.0 + 0.1 * (clock * 0.21).sin() + 0.05 * (clock * 0.77).sin() } else { 1.0 };
        let total = self.cum[self.cum.len() - 1];
        let mut at = self.at + self.dir * self.speed * k * dt;
        match self.repeat {
            Repeat::Once => {
                self.at = at.min(total);
                return at >= total;
            }
            Repeat::Loop => at = at.rem_euclid(total),
            Repeat::PingPong => {
                let mut phase = if self.dir > 0.0 { at } else { 2.0 * total - at };
                phase = phase.rem_euclid(2.0 * total);
                (at, self.dir) = if phase <= total { (phase, 1.0) } else { (2.0 * total - phase, -1.0) };
            }
        }
        self.at = at;
        false
    }

    fn point(&self) -> Pt {
        let i = self.cum.partition_point(|&c| c <= self.at).clamp(1, self.pts.len() - 1);
        let (a, b) = (self.pts[i - 1], self.pts[i]);
        let t = ((self.at - self.cum[i - 1]) / (self.cum[i] - self.cum[i - 1])).clamp(0.0, 1.0);
        let dlon = wrap(b.1 - a.1); // 跨越換日線走短邊
        (a.0 + (b.0 - a.0) * t, wrap(a.1 + dlon * t))
    }
}

/// 解析 GPX：優先軌跡點，其次路線點，最後航點。
pub fn parse_gpx(data: &[u8]) -> Vec<Pt> {
    use quick_xml::{Reader, events::Event};
    let mut out: [Vec<Pt>; 3] = Default::default();
    let mut rd = Reader::from_reader(data);
    let mut buf = Vec::new();
    loop {
        match rd.read_event_into(&mut buf) {
            Ok(Event::Start(e)) | Ok(Event::Empty(e)) => {
                let slot = match e.local_name().as_ref() {
                    b"trkpt" => 0,
                    b"rtept" => 1,
                    b"wpt" => 2,
                    _ => {
                        buf.clear();
                        continue;
                    }
                };
                let get = |k: &[u8]| -> Option<f64> {
                    e.attributes().flatten().find(|a| a.key.as_ref() == k).and_then(|a| std::str::from_utf8(&a.value).ok()?.trim().parse().ok())
                };
                if let (Some(la), Some(lo)) = (get(b"lat"), get(b"lon"))
                    && valid((la, lo))
                {
                    out[slot].push((la, lo));
                }
            }
            Ok(Event::Eof) => break,
            Err(_) => return Vec::new(),
            _ => {}
        }
        buf.clear();
    }
    out.into_iter().find(|v| !v.is_empty()).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;
    const T: Pt = (25.0340, 121.5645);

    #[test]
    fn joystick_moves_right_distance_and_direction() {
        let mut e = Engine::new(T);
        e.joystick(90.0, 2.0);
        for _ in 0..100 {
            e.step(0.5);
        }
        assert!((distance(T, e.pos()) - 100.0).abs() < 0.01);
        assert!(e.pos().1 > T.1 && (e.pos().0 - T.0).abs() < 1e-5);
        e.joystick(0.0, 0.0);
        let p = e.pos();
        e.step(10.0);
        assert_eq!(p, e.pos());
        assert_eq!(e.mode(), Mode::Hold);
    }
    #[test]
    fn route_once_stops_at_end() {
        let end = offset(T, 0.0, 100.0);
        let mut e = Engine::new((0.0, 0.0));
        assert!(e.start_route(&[T, offset(T, 0.0, 50.0), end], 10.0, Repeat::Once, false));
        e.step(5.0);
        assert!((distance(T, e.pos()) - 50.0).abs() < 0.1);
        e.set_paused(true);
        e.step(100.0);
        assert!((distance(T, e.pos()) - 50.0).abs() < 0.1);
        e.set_paused(false);
        e.step(100.0);
        assert!(distance(end, e.pos()) < 0.01);
        assert_eq!(e.mode(), Mode::Hold);
    }
    #[test]
    fn ping_pong_and_loop() {
        let end = offset(T, 90.0, 100.0);
        let mut e = Engine::new(T);
        e.start_route(&[T, end], 10.0, Repeat::PingPong, false);
        for (dt, want) in [(8.0, 80.0), (4.0, 80.0), (8.0, 0.0), (3.0, 30.0), (20.0, 30.0)] {
            e.step(dt);
            assert!((distance(T, e.pos()) - want).abs() < 0.1, "want {want} got {}", distance(T, e.pos()));
        }
        e.start_route(&[T, end], 10.0, Repeat::Loop, false);
        e.step(15.0);
        assert!((distance(T, e.pos()) - 50.0).abs() < 0.1);
        e.step(10.0);
        assert!((distance(T, e.pos()) - 50.0).abs() < 0.1);
    }
    #[test]
    fn never_jumps_and_speed_varies_within_bounds() {
        let pts: Vec<Pt> = (0..9).map(|i| offset(T, i as f64 * 45.0, 200.0)).collect();
        for rep in [Repeat::Loop, Repeat::PingPong] {
            let mut e = Engine::new(T);
            e.start_route(&pts, 3.0, rep, true);
            let mut last = e.pos();
            for _ in 0..5000 {
                let p = e.step(1.0);
                assert!(distance(last, p) <= 3.0 * 1.151, "{}", distance(last, p));
                last = p;
            }
        }
    }
    #[test]
    fn dateline_and_bad_input() {
        let mut e = Engine::new(T);
        assert!(e.start_route(&[(0.0, 179.999), (0.0, -179.999)], 1.0, Repeat::Once, false));
        e.step(100.0);
        assert!(e.pos().1.abs() > 179.99);
        assert!(!e.start_route(&[T], 1.0, Repeat::Once, false));
        assert!(!e.start_route(&[T, T], 1.0, Repeat::Loop, false));
        assert!(!e.start_route(&[T, (0.0, 0.0)], f64::NAN, Repeat::Loop, false));
    }
    #[test]
    fn gpx() {
        let g = br#"<?xml version="1.0"?><gpx><wpt lat="1" lon="1"/><trk><trkseg><trkpt lat="25.03" lon="121.56"><ele>5</ele></trkpt><trkpt lon="121.57" lat="25.04"/><trkpt lat="999" lon="0"/></trkseg></trk></gpx>"#;
        assert_eq!(parse_gpx(g), vec![(25.03, 121.56), (25.04, 121.57)]);
        assert!(parse_gpx(b"not xml").is_empty());
    }
}
