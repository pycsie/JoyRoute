//! JoyRoute 核心，對 Swift 提供 C 介面。
//! `jr_start`、`jr_mount`、`jr_stop` 會阻塞，請在背景佇列呼叫；其餘立即返回。

mod engine;
mod link;
mod loopback;

use std::{
    ffi::{CStr, c_char},
    net::IpAddr,
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{Arc, Mutex, MutexGuard, OnceLock},
    time::{Duration, Instant},
};

use engine::{Engine, Pt, Repeat, parse_gpx, valid};
use idevice::dvt::location_simulation::LocationSimulationClient;
use link::*;
use tokio::{runtime::Runtime, sync::{oneshot, watch}, time::timeout};

const TICK: Duration = Duration::from_millis(500);
const HEARTBEAT: Duration = Duration::from_secs(3);
/// 用行動數據時，要等 App 暫時關掉它才連得回去，所以至少試一小時；期間位置和路線進度都保留。
const MAX_RETRY: u32 = 1200;

const S_IDLE: i32 = 0;
const S_ACTIVE: i32 = 1;
const S_RECONNECTING: i32 = 2;
const S_FAILED: i32 = 3;

struct Session {
    engine: Arc<Mutex<Engine>>,
    state: Arc<Mutex<i32>>,
    stop: watch::Sender<bool>,
    task: std::thread::JoinHandle<Result<(), Fail>>,
}

static SESSION: Mutex<Option<Session>> = Mutex::new(None);
static ERROR: Mutex<String> = Mutex::new(String::new());

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn rt() -> &'static Runtime {
    static RT: OnceLock<Runtime> = OnceLock::new();
    RT.get_or_init(|| tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build().expect("runtime"))
}

fn report(r: Result<i32, Fail>) -> i32 {
    match r {
        Ok(c) => c,
        Err(f) => {
            *lock(&ERROR) = f.msg;
            f.code
        }
    }
}

fn guard(f: impl FnOnce() -> Result<i32, Fail>) -> i32 {
    report(catch_unwind(AssertUnwindSafe(f)).unwrap_or_else(|_| Err(fail(-99, "internal", "panic"))))
}

unsafe fn bytes<'a>(p: *const u8, n: usize) -> Result<&'a [u8], Fail> {
    if p.is_null() || n == 0 {
        return Err(fail(E_ARG, "argument", "empty"));
    }
    Ok(unsafe { std::slice::from_raw_parts(p, n) })
}

unsafe fn target(pairing: *const u8, n: usize, ip: *const c_char) -> Result<(Pairing, IpAddr), Fail> {
    let pairing = Pairing::parse(unsafe { bytes(pairing, n) }?)?;
    if ip.is_null() {
        return Err(fail(E_ARG, "ip", "null"));
    }
    let ip = unsafe { CStr::from_ptr(ip) }.to_str().ok().and_then(|s| s.trim().parse().ok());
    Ok((pairing, ip.ok_or_else(|| fail(E_ARG, "ip", "invalid"))?))
}

enum End {
    Stopped(Result<(), Fail>),
    Lost(Fail),
}

/// 持有一條連線並持續送出座標。連線一斷模擬就會結束，所以必須保持開啟。
async fn drive(
    mut link: Link,
    engine: &Mutex<Engine>,
    stop: &mut watch::Receiver<bool>,
    mut on_ready: impl FnMut(),
) -> End {
    let mut server = match link.dvt().await {
        Ok(s) => s,
        Err(f) => return End::Lost(f),
    };
    let mut sim = match timeout(Duration::from_secs(10), LocationSimulationClient::new(&mut server)).await {
        Ok(Ok(s)) => s,
        Ok(Err(e)) => return End::Lost(fail(E_SERVICE, "location service", e)),
        Err(e) => return End::Lost(fail(E_SERVICE, "location service", e)),
    };
    let mut sent: Option<(Pt, Instant)> = None;
    let mut last = Instant::now();
    let mut tick = tokio::time::interval(TICK);
    tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    loop {
        tokio::select! {
            biased;
            _ = stop.changed() => {
                let r = match timeout(Duration::from_secs(5), sim.clear()).await {
                    Ok(Ok(())) => Ok(()),
                    Ok(Err(e)) => Err(fail(E_SERVICE, "clear", e)),
                    Err(e) => Err(fail(E_SERVICE, "clear", e)),
                };
                return End::Stopped(r);
            }
            _ = tick.tick() => {}
        }
        // App 被系統暫停後醒來時，最多補走 2 秒，避免瞬間跳一大段。
        let dt = last.elapsed().as_secs_f64().min(2.0);
        last = Instant::now();
        let p = lock(engine).step(dt);
        if sent.is_some_and(|(q, t)| q == p && t.elapsed() < HEARTBEAT) {
            continue;
        }
        match timeout(Duration::from_secs(5), sim.set(p.0, p.1)).await {
            Ok(Ok(())) => {
                if sent.is_none() {
                    on_ready();
                }
                sent = Some((p, Instant::now()));
            }
            Ok(Err(e)) => return End::Lost(fail(E_SERVICE, "set", e)),
            Err(e) => return End::Lost(fail(E_SERVICE, "set", e)),
        }
    }
}

async fn supervise(
    first: Link,
    pairing: Pairing,
    ip: IpAddr,
    engine: Arc<Mutex<Engine>>,
    state: Arc<Mutex<i32>>,
    mut stop: watch::Receiver<bool>,
    ready: oneshot::Sender<Result<(), Fail>>,
) -> Result<(), Fail> {
    let mut ready = Some(ready);
    let mut link = Some(first);
    let mut tries = 0;
    loop {
        let result = match link.take() {
            Some(l) => Ok(l),
            None => tokio::select! {
                _ = stop.changed() => return Err(fail(E_SERVICE, "stop", "stopped while disconnected")),
                r = Link::open(&pairing, ip) => r,
            },
        };
        let lost = match result {
            Ok(l) => {
                let end = drive(l, &engine, &mut stop, || {
                    tries = 0;
                    *lock(&state) = S_ACTIVE;
                    if let Some(r) = ready.take() {
                        let _ = r.send(Ok(()));
                    }
                })
                .await;
                match end {
                    End::Stopped(r) => return r,
                    End::Lost(f) => f,
                }
            }
            Err(f) => f,
        };
        // 第一次就失敗：直接回報，不重試。
        if let Some(r) = ready.take() {
            let _ = r.send(Err(lost.clone()));
            return Err(lost);
        }
        *lock(&ERROR) = lost.msg.clone();
        tries += 1;
        if tries > MAX_RETRY {
            *lock(&state) = S_FAILED;
            return Err(lost);
        }
        *lock(&state) = S_RECONNECTING;
        tokio::select! {
            _ = stop.changed() => return Err(fail(E_SERVICE, "stop", "stopped while disconnected")),
            _ = tokio::time::sleep(Duration::from_secs(tries.min(3) as u64)) => {}
        }
    }
}

fn stop_session() -> Result<(), Fail> {
    let Some(s) = lock(&SESSION).take() else { return Ok(()) };
    let _ = s.stop.send(true);
    // 工作執行緒的每個步驟都有逾時，因此 join 一定會結束。
    s.task.join().unwrap_or_else(|_| Err(fail(E_SERVICE, "stop", "worker panicked")))
}

/// 1 = RPPairing 格式，2 = 舊版 lockdown 格式，負數 = 無法辨識。
///
/// # Safety
/// `p` 必須指向 `n` 個可讀位元組。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jr_check_pairing(p: *const u8, n: usize) -> i32 {
    guard(|| {
        Ok(match Pairing::parse(unsafe { bytes(p, n) }?)? {
            Pairing::Remote(_) => 1,
            Pairing::Lockdown(_) => 2,
        })
    })
}

/// 開始模擬。0 = 成功，1 = 需要先呼叫 `jr_mount`，負數 = 失敗。
///
/// # Safety
/// `pairing` 必須指向 `n` 個可讀位元組，`ip` 為 C 字串。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jr_start(pairing: *const u8, n: usize, ip: *const c_char, lat: f64, lon: f64) -> i32 {
    guard(|| {
        let (pairing, ip) = unsafe { target(pairing, n, ip) }?;
        if !valid((lat, lon)) {
            return Err(fail(E_ARG, "coordinate", (lat, lon)));
        }
        let _ = stop_session();
        rt().block_on(async {
            let mut link = Link::open(&pairing, ip).await?;
            if !link.image_mounted().await? {
                return Ok(NEEDS_IMAGE);
            }
            let engine = Arc::new(Mutex::new(Engine::new((lat, lon))));
            let state = Arc::new(Mutex::new(S_IDLE));
            let (stop, stop_rx) = watch::channel(false);
            let (tx, rx) = oneshot::channel();
            let (e, s) = (engine.clone(), state.clone());
            let task = std::thread::spawn(move || rt().block_on(supervise(link, pairing, ip, e, s, stop_rx, tx)));
            rx.await.map_err(|e| fail(E_SERVICE, "start", e))??;
            *lock(&SESSION) = Some(Session { engine, state, stop, task });
            Ok(0)
        })
    })
}

/// 掛載開發者映像。iPhone 每次重開機後需要一次，過程需要網路。
///
/// # Safety
/// 各指標必須指向對應長度的可讀位元組，`ip` 為 C 字串。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jr_mount(
    pairing: *const u8, n: usize, ip: *const c_char,
    image: *const u8, image_n: usize,
    trust: *const u8, trust_n: usize,
    manifest: *const u8, manifest_n: usize,
) -> i32 {
    guard(|| {
        let (pairing, ip) = unsafe { target(pairing, n, ip) }?;
        let (i, t, m) = unsafe { (bytes(image, image_n)?, bytes(trust, trust_n)?, bytes(manifest, manifest_n)?) };
        rt().block_on(async {
            let mut link = Link::open(&pairing, ip).await?;
            if !link.image_mounted().await? {
                link.mount(i.to_vec(), t.to_vec(), m.to_vec()).await?;
            }
            Ok(0)
        })
    })
}

/// 清除模擬並斷線。0 = 裝置確認已恢復真實定位。
#[unsafe(no_mangle)]
pub extern "C" fn jr_stop() -> i32 {
    guard(|| stop_session().map(|_| 0))
}

fn with_engine(f: impl FnOnce(&mut Engine) -> bool) -> i32 {
    guard(|| {
        let s = lock(&SESSION);
        let s = s.as_ref().ok_or_else(|| fail(E_SERVICE, "session", "not started"))?;
        let ok = f(&mut lock(&s.engine));
        if ok { Ok(0) } else { Err(fail(E_ARG, "argument", "invalid")) }
    })
}

/// 瞬移。
#[unsafe(no_mangle)]
pub extern "C" fn jr_teleport(lat: f64, lon: f64) -> i32 {
    with_engine(|e| {
        let ok = valid((lat, lon));
        if ok {
            e.teleport((lat, lon));
        }
        ok
    })
}

/// 搖桿：方位角（度，北為 0）與速度（m/s）；速度 0 代表放開。
#[unsafe(no_mangle)]
pub extern "C" fn jr_joystick(bearing: f64, speed: f64) -> i32 {
    with_engine(|e| {
        e.joystick(bearing, speed);
        true
    })
}

/// 沿路線移動。`coords` 為 lat, lon 交錯排列，共 `count` 個點。
/// `repeat`：0 單次、1 循環、2 來回。
///
/// # Safety
/// `coords` 必須指向 `count * 2` 個 double。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jr_route(coords: *const f64, count: usize, speed: f64, repeat: i32, vary: bool) -> i32 {
    if coords.is_null() || count < 2 {
        return report(Err(fail(E_ARG, "route", "needs two points")));
    }
    let pts: Vec<Pt> = unsafe { std::slice::from_raw_parts(coords, count * 2) }.chunks_exact(2).map(|c| (c[0], c[1])).collect();
    let repeat = match repeat {
        1 => Repeat::Loop,
        2 => Repeat::PingPong,
        _ => Repeat::Once,
    };
    with_engine(|e| e.start_route(&pts, speed, repeat, vary))
}

#[unsafe(no_mangle)]
pub extern "C" fn jr_pause(paused: bool) -> i32 {
    with_engine(|e| {
        e.set_paused(paused);
        true
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn jr_route_speed(speed: f64) -> i32 {
    with_engine(|e| {
        e.set_route_speed(speed);
        true
    })
}

#[repr(C)]
#[derive(Default)]
pub struct JRStatus {
    pub state: i32,
    pub mode: i32,
    pub paused: bool,
    pub lat: f64,
    pub lon: f64,
    pub progress: f64,
}

#[unsafe(no_mangle)]
pub extern "C" fn jr_status() -> JRStatus {
    let s = lock(&SESSION);
    let Some(s) = s.as_ref() else { return JRStatus::default() };
    let e = lock(&s.engine);
    let (lat, lon) = e.pos();
    let state = if s.task.is_finished() { S_FAILED } else { *lock(&s.state) };
    JRStatus { state, mode: e.mode() as i32, paused: e.paused(), lat, lon, progress: e.progress() }
}

/// 解析 GPX，最多寫入 `cap` 個點，回傳檔案內的總點數。`out` 可為 NULL（只計數）。
///
/// # Safety
/// `out` 若非 NULL，必須能寫入 `cap * 2` 個 double。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jr_gpx(p: *const u8, n: usize, out: *mut f64, cap: usize) -> usize {
    let Ok(b) = (unsafe { bytes(p, n) }) else { return 0 };
    let pts = catch_unwind(|| parse_gpx(b)).unwrap_or_default();
    if !out.is_null() {
        for (i, q) in pts.iter().take(cap).enumerate() {
            unsafe {
                *out.add(i * 2) = q.0;
                *out.add(i * 2 + 1) = q.1;
            }
        }
    }
    pts.len()
}

/// 啟動手機內的 WireGuard 對端（可重複呼叫，只會啟動一次）。
///
/// # Safety
/// 兩個指標都必須指向 32 個可讀位元組。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jr_loopback_start(server_private: *const u8, client_public: *const u8) -> i32 {
    static STARTED: std::sync::Once = std::sync::Once::new();
    guard(|| {
        let key = |p| -> Result<[u8; 32], Fail> {
            unsafe { bytes(p, 32) }?.try_into().map_err(|e| fail(E_ARG, "key", e))
        };
        let (secret, client) = (key(server_private)?, key(client_public)?);
        STARTED.call_once(|| {
            rt().spawn(loopback::serve(secret, client, loopback::PORT));
        });
        Ok(0)
    })
}

/// WireGuard 隧道目前是否連著。
#[unsafe(no_mangle)]
pub extern "C" fn jr_loopback_connected() -> bool {
    loopback::connected()
}

/// 複製最近一次錯誤訊息（一定以 NUL 結尾）。
///
/// # Safety
/// `buf` 必須能寫入 `cap` 個位元組。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn jr_error(buf: *mut c_char, cap: usize) {
    if buf.is_null() || cap == 0 {
        return;
    }
    let msg = lock(&ERROR).replace('\0', " ");
    let mut n = msg.len().min(cap - 1);
    while !msg.is_char_boundary(n) {
        n -= 1;
    }
    unsafe {
        std::ptr::copy_nonoverlapping(msg.as_ptr(), buf.cast(), n);
        *buf.add(n) = 0;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use idevice::remote_pairing::RpPairingFile;

    fn last_error() -> String {
        let mut b = [0 as c_char; 256];
        unsafe {
            jr_error(b.as_mut_ptr(), b.len());
            CStr::from_ptr(b.as_ptr()).to_str().unwrap().to_owned()
        }
    }

    #[test]
    fn failures_are_reported_not_crashes() {
        let good = RpPairingFile::generate("test").to_bytes();
        unsafe {
            assert_eq!(jr_check_pairing(good.as_ptr(), good.len()), 1);
            assert_eq!(jr_check_pairing(b"junk".as_ptr(), 4), E_PAIRING);
            assert_eq!(jr_check_pairing(std::ptr::null(), 0), E_ARG);
            // 本機沒有服務在聽：應回報「連不到」，而不是卡住。
            assert_eq!(jr_start(good.as_ptr(), good.len(), c"127.0.0.1".as_ptr(), 25.0, 121.0), E_UNREACHABLE);
            assert!(last_error().contains("connect"));
            assert_eq!(jr_start(good.as_ptr(), good.len(), c"x".as_ptr(), 25.0, 121.0), E_ARG);
            assert_eq!(jr_start(good.as_ptr(), good.len(), c"127.0.0.1".as_ptr(), 95.0, 121.0), E_ARG);
        }
        assert_eq!(jr_teleport(25.0, 121.0), E_SERVICE);
        assert_eq!(jr_stop(), 0);
        assert_eq!(jr_status().state, S_IDLE);
    }
}
