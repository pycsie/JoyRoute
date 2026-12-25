//! 透過 loopback VPN 連回本機的開發者服務。

use std::{net::{IpAddr, SocketAddr}, time::Duration};

use idevice::{
    IdeviceService, ReadWrite,
    core_device_proxy::CoreDeviceProxy,
    dvt::remote_server::RemoteServerClient,
    lockdown::LockdownClient,
    mobile_image_mounter::ImageMounter,
    pairing_file::PairingFile,
    provider::TcpProvider,
    remote_pairing::{RemotePairingClient, RpPairingFile, RpPairingSocket, connect_tls_psk_tunnel_native},
    rsd::RsdHandshake,
    tcp::{adapter::Adapter, handle::AdapterHandle},
};
use tokio::{net::TcpStream, time::timeout};

const RP_PORT: u16 = 49152;
const HOST: &str = "JoyRoute";

#[derive(Debug, Clone)]
pub struct Fail {
    pub code: i32,
    pub msg: String,
}
pub const E_ARG: i32 = -1;
pub const E_PAIRING: i32 = -2;
pub const E_UNREACHABLE: i32 = -3;
pub const E_REJECTED: i32 = -4;
pub const E_TUNNEL: i32 = -5;
pub const E_IMAGE: i32 = -6;
pub const E_SERVICE: i32 = -7;
pub const NEEDS_IMAGE: i32 = 1;

pub fn fail(code: i32, what: &str, e: impl std::fmt::Debug) -> Fail {
    Fail { code, msg: format!("{what}: {e:?}") }
}

#[derive(Clone)]
pub enum Pairing {
    Remote(RpPairingFile),
    Lockdown(PairingFile),
}

impl Pairing {
    pub fn parse(b: &[u8]) -> Result<Self, Fail> {
        if let Ok(p) = RpPairingFile::from_bytes(b) {
            return Ok(Self::Remote(p));
        }
        PairingFile::from_bytes(b).map(Self::Lockdown).map_err(|e| fail(E_PAIRING, "pairing file", e))
    }
}

pub struct Link {
    adapter: AdapterHandle,
    rsd_port: u16,
    rsd: RsdHandshake,
}

impl Link {
    pub async fn open(pairing: &Pairing, ip: IpAddr) -> Result<Self, Fail> {
        timeout(Duration::from_secs(40), Self::open_inner(pairing, ip)).await.map_err(|e| fail(E_TUNNEL, "tunnel", e))?
    }

    async fn open_inner(pairing: &Pairing, ip: IpAddr) -> Result<Self, Fail> {
        let (mut adapter, rsd_port) = match pairing {
            Pairing::Remote(f) => {
                let mut rpc = RemotePairingClient::new(RpPairingSocket::new(dial(ip, RP_PORT).await?), HOST);
                rpc.attempt_pair_verify().await.map_err(|e| fail(E_REJECTED, "pair handshake", e))?;
                // 只驗證既有配對，不自動重新配對。
                rpc.validate_pairing(&mut f.clone()).await.map_err(|e| fail(E_REJECTED, "pair verify", e))?;
                let port = rpc.create_tcp_listener().await.map_err(|e| fail(E_TUNNEL, "listener", e))?;
                let tun = connect_tls_psk_tunnel_native(dial(ip, port).await?, rpc.encryption_key())
                    .await
                    .map_err(|e| fail(E_TUNNEL, "tls tunnel", e))?;
                let addr = |s: &str| s.parse::<IpAddr>().map_err(|e| fail(E_TUNNEL, "tunnel address", e));
                let (me, dev) = (addr(&tun.info.client_address)?, addr(&tun.info.server_address)?);
                let (mtu, rsd) = (tun.info.mtu as usize, tun.info.server_rsd_port);
                let mut a = Adapter::new(Box::new(tun.into_inner()), me, dev);
                a.set_mss(mtu.clamp(1280, 8192) - 60);
                (a.to_async_handle(), rsd)
            }
            Pairing::Lockdown(f) => {
                dial(ip, 62078).await?;
                let p = TcpProvider { addr: ip, scope_id: None, pairing_file: f.clone(), label: HOST.into() };
                let proxy = CoreDeviceProxy::connect(&p).await.map_err(|e| fail(E_REJECTED, "device proxy", e))?;
                let rsd = proxy.tunnel_info().server_rsd_port;
                let a = proxy.create_software_tunnel().map_err(|e| fail(E_TUNNEL, "software tunnel", e))?;
                (a.to_async_handle(), rsd)
            }
        };
        let rsd = handshake(&mut adapter, rsd_port).await?;
        Ok(Self { adapter, rsd_port, rsd })
    }

    pub async fn image_mounted(&mut self) -> Result<bool, Fail> {
        let work = async {
            let mut m: ImageMounter = self.rsd.connect(&mut self.adapter).await.map_err(|e| fail(E_IMAGE, "mounter", e))?;
            m.copy_devices().await.map(|v| !v.is_empty()).map_err(|e| fail(E_IMAGE, "mounted images", e))
        };
        timeout(Duration::from_secs(15), work).await.map_err(|e| fail(E_IMAGE, "mounted images", e))?
    }

    pub async fn mount(&mut self, image: Vec<u8>, trust: Vec<u8>, manifest: Vec<u8>) -> Result<(), Fail> {
        let work = async {
            let mut ld: LockdownClient = self.rsd.connect(&mut self.adapter).await.map_err(|e| fail(E_IMAGE, "lockdown", e))?;
            let chip = ld.get_value(Some("UniqueChipID"), None).await.map_err(|e| fail(E_IMAGE, "chip id", e))?;
            let chip = chip.as_unsigned_integer().ok_or_else(|| fail(E_IMAGE, "chip id", "not an integer"))?;
            let mut m: ImageMounter = self.rsd.connect(&mut self.adapter).await.map_err(|e| fail(E_IMAGE, "mounter", e))?;
            m.mount_personalized_rsd(&mut self.adapter, &mut self.rsd, image, trust, &manifest, None, chip)
                .await
                .map_err(|e| fail(E_IMAGE, "mount", e))
        };
        timeout(Duration::from_secs(120), work).await.map_err(|e| fail(E_IMAGE, "mount", e))?
    }

    /// 掛載映像後服務清單會變，所以先重新握手再找 DVT。
    pub async fn dvt(&mut self) -> Result<RemoteServerClient<Box<dyn ReadWrite>>, Fail> {
        let work = async {
            self.rsd = handshake(&mut self.adapter, self.rsd_port).await?;
            let mut s: RemoteServerClient<Box<dyn ReadWrite>> =
                self.rsd.connect(&mut self.adapter).await.map_err(|e| fail(E_SERVICE, "dvt", e))?;
            // 伺服器連上後會先送出能力清單，讀掉才開頻道。
            s.read_message(0).await.map_err(|e| fail(E_SERVICE, "dvt hello", e))?;
            Ok(s)
        };
        timeout(Duration::from_secs(15), work).await.map_err(|e| fail(E_SERVICE, "dvt", e))?
    }
}

async fn handshake(a: &mut AdapterHandle, port: u16) -> Result<RsdHandshake, Fail> {
    let s = a.connect(port).await.map_err(|e| fail(E_TUNNEL, "rsd connect", e))?;
    RsdHandshake::new(s).await.map_err(|e| fail(E_TUNNEL, "rsd handshake", e))
}

async fn dial(ip: IpAddr, port: u16) -> Result<TcpStream, Fail> {
    // WireGuard 每 5 秒才重試一次握手，所以等久一點。
    match timeout(Duration::from_secs(12), TcpStream::connect(SocketAddr::new(ip, port))).await {
        Ok(Ok(s)) => Ok(s),
        Ok(Err(e)) => Err(fail(E_UNREACHABLE, "connect", e)),
        Err(e) => Err(fail(E_UNREACHABLE, "connect", e)),
    }
}
