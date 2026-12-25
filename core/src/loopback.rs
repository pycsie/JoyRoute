//! 手機內的 WireGuard 對端。
//!
//! WireGuard App 把送往 10.7.0.1 的封包加密後交到這裡，我們對調來源與目的位址
//! 再送回去，iPhone 就會把它當成外部裝置連進來的連線。只監聽 127.0.0.1，
//! 只處理 10.7.0.1，封包不會離開手機。

use std::{
    net::{Ipv4Addr, SocketAddr},
    sync::atomic::{AtomicU64, Ordering},
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use boringtun::{
    noise::{Tunn, TunnResult},
    x25519::{PublicKey, StaticSecret},
};
use tokio::net::UdpSocket;

pub const PORT: u16 = 51830;
const PEER: [u8; 4] = [10, 7, 0, 1];
const MAX: usize = 65_536;

/// 最近一次收到有效封包的時間（Unix 秒），0 代表還沒有。
static LAST_SEEN: AtomicU64 = AtomicU64::new(0);

fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs())
}

/// 隧道是否連著。設定檔的 keepalive 是 10 秒，所以容許漏掉兩次。
pub fn connected() -> bool {
    let t = LAST_SEEN.load(Ordering::Relaxed);
    t != 0 && now().saturating_sub(t) < 35
}

/// 對調 IPv4 來源與目的位址。檢查碼是加總，順序對調不影響結果。
fn reflect(p: &mut [u8]) -> bool {
    if p.len() < 20 || p[0] >> 4 != 4 || p[16..20] != PEER {
        return false;
    }
    let (a, b) = p[12..20].split_at_mut(4);
    a.swap_with_slice(b);
    true
}

fn tunnel(secret: &[u8; 32], client: &[u8; 32]) -> Tunn {
    Tunn::new(StaticSecret::from(*secret), PublicKey::from(*client), None, None, 1, None)
}

pub async fn serve(secret: [u8; 32], client: [u8; 32], port: u16) {
    loop {
        // App 暫停後 iOS 可能收回 socket，出錯就重新綁定。
        if let Ok(sock) = UdpSocket::bind((Ipv4Addr::LOCALHOST, port)).await {
            let _ = run(&sock, &secret, &client).await;
        }
        tokio::time::sleep(Duration::from_millis(500)).await;
    }
}

async fn run(sock: &UdpSocket, secret: &[u8; 32], client: &[u8; 32]) -> std::io::Result<()> {
    let mut tun = tunnel(secret, client);
    let mut peer: Option<SocketAddr> = None;
    let (mut rx, mut plain, mut out) = (vec![0u8; MAX], vec![0u8; MAX], vec![0u8; MAX]);
    let mut timer = tokio::time::interval(Duration::from_millis(250));
    timer.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    loop {
        tokio::select! {
            r = sock.recv_from(&mut rx) => {
                let (n, from) = r?;
                let mut input = &rx[..n];
                loop {
                    match tun.decapsulate(Some(from.ip()), input, &mut plain) {
                        // 依函式庫規定，回送後要再以空資料呼叫，直到沒有待送封包。
                        TunnResult::WriteToNetwork(b) => {
                            peer = Some(from);
                            LAST_SEEN.store(now(), Ordering::Relaxed);
                            send(sock, b, from).await?;
                            input = &[];
                            continue;
                        }
                        TunnResult::WriteToTunnelV4(p, _) => {
                            peer = Some(from);
                            LAST_SEEN.store(now(), Ordering::Relaxed);
                            if reflect(p)
                                && let TunnResult::WriteToNetwork(b) = tun.encapsulate(p, &mut out)
                            {
                                send(sock, b, from).await?;
                            }
                        }
                        // 通過驗證的 keepalive 也會回傳 Done。
                        TunnResult::Done if n > 0 => LAST_SEEN.store(now(), Ordering::Relaxed),
                        _ => {}
                    }
                    break;
                }
            }
            _ = timer.tick() => {
                if let (TunnResult::WriteToNetwork(b), Some(to)) = (tun.update_timers(&mut out), peer) {
                    send(sock, b, to).await?;
                }
                if tun.is_expired() {
                    tun = tunnel(secret, client);
                }
            }
        }
    }
}

/// 對端暫時不在時 send 會回報錯誤，這不代表 socket 壞掉。
async fn send(sock: &UdpSocket, b: &[u8], to: SocketAddr) -> std::io::Result<()> {
    match sock.send_to(b, to).await {
        Err(e) if e.kind() != std::io::ErrorKind::ConnectionRefused => Err(e),
        _ => Ok(()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn packet(dst: [u8; 4]) -> Vec<u8> {
        let mut p = vec![0u8; 48];
        p[0] = 0x45;
        p[3] = 48;
        p[9] = 6;
        p[12..16].copy_from_slice(&[10, 7, 0, 10]);
        p[16..20].copy_from_slice(&dst);
        p[20..].fill(0xAB);
        p
    }

    /// 送一個封包，回傳收到的明文；逾時回傳 None。
    async fn exchange(sock: &UdpSocket, tun: &mut Tunn, p: &[u8]) -> Option<Vec<u8>> {
        let (mut a, mut rx, mut b) = (vec![0u8; 2048], vec![0u8; 2048], vec![0u8; 2048]);
        if let TunnResult::WriteToNetwork(d) = tun.encapsulate(p, &mut a) {
            sock.send(d).await.unwrap();
        }
        loop {
            let n = tokio::time::timeout(Duration::from_millis(700), sock.recv(&mut rx)).await.ok()?.ok()?;
            let mut input = &rx[..n];
            loop {
                match tun.decapsulate(None, input, &mut b) {
                    TunnResult::WriteToNetwork(d) => {
                        sock.send(d).await.unwrap();
                        input = &[];
                    }
                    TunnResult::WriteToTunnelV4(d, _) => return Some(d.to_vec()),
                    _ => break,
                }
            }
        }
    }

    #[tokio::test]
    async fn wireguard_client_gets_its_packets_reflected() {
        let (srv, cli) = ([7u8; 32], [9u8; 32]);
        let pubkey = |s: [u8; 32]| PublicKey::from(&StaticSecret::from(s));
        let port = 51931;
        tokio::spawn(serve(srv, pubkey(cli).to_bytes(), port));
        tokio::time::sleep(Duration::from_millis(100)).await;
        let new_client = || Tunn::new(StaticSecret::from(cli), pubkey(srv), None, Some(10), 5, None);

        // 兩輪：第二輪模擬使用者關掉再打開 WireGuard。
        for _ in 0..2 {
            let sock = UdpSocket::bind("127.0.0.1:0").await.unwrap();
            sock.connect(("127.0.0.1", port)).await.unwrap();
            let mut tun = new_client();
            let sent = packet(PEER);
            for _ in 0..20 {
                let got = exchange(&sock, &mut tun, &sent).await.expect("reflected");
                assert_eq!(got[12..16], PEER);
                assert_eq!(got[16..20], [10, 7, 0, 10]);
                assert_eq!(got[20..], sent[20..]);
            }
            assert!(exchange(&sock, &mut tun, &packet([8, 8, 8, 8])).await.is_none(), "其他目的地必須丟棄");
            // 重新握手的時間戳必須遞增。
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        assert!(connected());

        // 金鑰不對的對端得不到回應。
        let sock = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        sock.connect(("127.0.0.1", port)).await.unwrap();
        let mut bad = Tunn::new(StaticSecret::from([3u8; 32]), pubkey(srv), None, None, 6, None);
        assert!(exchange(&sock, &mut bad, &packet(PEER)).await.is_none());
    }
}
