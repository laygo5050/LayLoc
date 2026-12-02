use std::{
    ffi::{CStr, CString, c_char},
    net::{IpAddr, SocketAddr},
    sync::{Mutex, OnceLock},
    time::Duration,
};

use idevice::{
    IdeviceError, IdeviceService, ReadWrite, RsdService,
    core_device_proxy::CoreDeviceProxy,
    dvt::{location_simulation::LocationSimulationClient, remote_server::RemoteServerClient},
    pairing_file::PairingFile,
    provider::TcpProvider,
    remote_pairing::{
        RemotePairingClient, RpPairingFile, RpPairingSocket, connect_tls_psk_tunnel_native,
        errors::RemotePairingError,
    },
    rsd::RsdHandshake,
    services::simulate_location::LocationSimulationService,
    tcp::adapter::Adapter,
};
use serde_json::{Value, json};
use tokio::{
    net::TcpStream,
    runtime::Runtime,
    sync::{mpsc, oneshot},
    time::{interval, timeout},
};

const LOCKDOWN_PORT: u16 = 62078;
const DEFAULT_RP_PORT: u16 = 49152;

enum SessionCommand {
    Update {
        latitude: f64,
        longitude: f64,
        reply: oneshot::Sender<Result<(), String>>,
    },
    Stop {
        reply: oneshot::Sender<Result<(), String>>,
    },
}

struct ActiveSession {
    addr: IpAddr,
    mode: String,
    cmd_tx: mpsc::Sender<SessionCommand>,
}

#[derive(Clone)]
struct ParsedPairing {
    rp: Option<RpPairingFile>,
    lockdown: Option<PairingFile>,
}

impl ParsedPairing {
    fn kind_label(&self) -> &'static str {
        match (&self.rp, &self.lockdown) {
            (Some(_), Some(_)) => "dual",
            (Some(_), None) => "remote_pairing",
            (None, Some(_)) => "lockdown",
            (None, None) => "invalid",
        }
    }

    fn udid(&self) -> Option<String> {
        self.lockdown.as_ref().and_then(|pf| pf.udid.clone())
    }

    fn identifier(&self) -> Option<String> {
        self.rp.as_ref().map(|rp| rp.identifier.clone())
    }

    fn host_id(&self) -> Option<String> {
        self.lockdown.as_ref().map(|pf| pf.host_id.clone())
    }

    fn system_buid(&self) -> Option<String> {
        self.lockdown.as_ref().map(|pf| pf.system_buid.clone())
    }
}

struct RemotePairingTunnel {
    rp_client: RemotePairingClient<RpPairingSocket<TcpStream>>,
    adapter: Adapter,
    rsd_port: u16,
    rp_port: u16,
}

fn runtime() -> &'static Runtime {
    static RT: OnceLock<Runtime> = OnceLock::new();
    RT.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_stack_size(4 * 1024 * 1024)
            .enable_all()
            .build()
            .expect("failed to create LayLoc tokio runtime")
    })
}

fn active_session() -> &'static Mutex<Option<ActiveSession>> {
    static SESSION: OnceLock<Mutex<Option<ActiveSession>>> = OnceLock::new();
    SESSION.get_or_init(|| Mutex::new(None))
}

fn to_c_json(value: Value) -> *mut c_char {
    CString::new(value.to_string())
        .unwrap_or_else(|_| {
            CString::new("{\"ok\":false,\"code\":\"SERIALIZE\",\"error\":\"json serialization failed\"}")
                .expect("static valid cstring")
        })
        .into_raw()
}

fn panic_payload_message(payload: Box<dyn std::any::Any + Send>) -> String {
    if let Some(s) = payload.downcast_ref::<&str>() {
        (*s).to_string()
    } else if let Some(s) = payload.downcast_ref::<String>() {
        s.clone()
    } else {
        "unknown panic".to_string()
    }
}

fn ffi_json_guard<F>(f: F) -> *mut c_char
where
    F: FnOnce() -> Value,
{
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)) {
        Ok(val) => to_c_json(val),
        Err(payload) => to_c_json(json!({
            "ok": false,
            "code": "NATIVE_PANIC",
            "error": format!("Native tunnel panicked: {}", panic_payload_message(payload)),
        })),
    }
}

fn parse_host_ip(host_ip: *const c_char) -> Result<String, String> {
    if host_ip.is_null() {
        return Ok("10.7.0.1".to_string());
    }
    let cstr = unsafe { CStr::from_ptr(host_ip) };
    let text = cstr.to_str().map_err(|_| "Host IP is not valid UTF-8".to_string())?.trim();
    if text.is_empty() {
        Ok("10.7.0.1".to_string())
    } else {
        Ok(text.to_string())
    }
}

/// Parses `"10.7.0.1"`, `"10.7.0.1:51234"`, or `"10.7.0.1:51234,49152"` into an IP address
/// and deduplicated Remote Pairing candidate ports (defaulting/falling back to `49152`).
fn parse_host_target(host_spec: &str) -> Result<(IpAddr, Vec<u16>), String> {
    let trimmed = host_spec.trim();
    if let Ok(addr) = trimmed.parse::<IpAddr>() {
        return Ok((addr, vec![DEFAULT_RP_PORT]));
    }

    if let Some((left, right)) = trimmed.rsplit_once(':') {
        let host_part = left.trim().trim_start_matches('[').trim_end_matches(']');
        if let Ok(addr) = host_part.parse::<IpAddr>() {
            let mut ports = Vec::new();
            for token in right.split(',') {
                let t = token.trim();
                if t.is_empty() {
                    continue;
                }
                let port: u16 = t
                    .parse()
                    .map_err(|e| format!("Invalid port '{t}' in tunnel target '{trimmed}': {e}"))?;
                if port > 0 && !ports.contains(&port) {
                    ports.push(port);
                }
            }
            if ports.is_empty() {
                return Err(format!("No valid ports in tunnel target '{trimmed}'"));
            }
            if !ports.contains(&DEFAULT_RP_PORT) {
                ports.push(DEFAULT_RP_PORT);
            }
            return Ok((addr, ports));
        }
    }

    Err(format!("Invalid tunnel host target '{trimmed}'"))
}

fn parse_pairing_bytes(bytes: *const u8, len: usize) -> Result<ParsedPairing, String> {
    if bytes.is_null() || len == 0 || len > 4_000_000 {
        return Err("Pairing file is empty or exceeds size limit.".to_string());
    }
    let slice = unsafe { std::slice::from_raw_parts(bytes, len) };
    let rp = RpPairingFile::from_bytes(slice);
    let lockdown = PairingFile::from_bytes(slice);

    match (rp.ok(), lockdown.ok()) {
        (None, None) => {
            let rp_err = RpPairingFile::from_bytes(slice)
                .err()
                .map(|e| e.to_string())
                .unwrap_or_default();
            let ld_err = PairingFile::from_bytes(slice)
                .err()
                .map(|e| e.to_string())
                .unwrap_or_default();
            Err(format!(
                "Invalid pairing file (neither RPPairing [{rp_err}] nor Lockdown [{ld_err}])."
            ))
        }
        (rp_opt, ld_opt) => Ok(ParsedPairing {
            rp: rp_opt,
            lockdown: ld_opt,
        }),
    }
}

fn build_provider(addr: IpAddr, pairing_file: PairingFile) -> TcpProvider {
    TcpProvider {
        addr,
        scope_id: None,
        pairing_file,
        label: "LayLoc-LocalTunnel".to_string(),
    }
}

async fn check_lockdown_tcp(addr: IpAddr) -> Result<(), (String, String)> {
    let sock_addr = SocketAddr::new(addr, LOCKDOWN_PORT);
    match timeout(Duration::from_secs(3), TcpStream::connect(sock_addr)).await {
        Ok(Ok(_stream)) => Ok(()),
        Ok(Err(err)) => Err((
            "VPN_OFF".to_string(),
            format!(
                "Cannot reach {sock_addr} ({err}). Please turn on LocalDevVPN / StosVPN and connect to Wi-Fi."
            ),
        )),
        Err(_) => Err((
            "VPN_OFF".to_string(),
            format!(
                "Timed out reaching {sock_addr}. Please turn on LocalDevVPN / StosVPN and connect to Wi-Fi."
            ),
        )),
    }
}

async fn connect_remote_pairing_tunnel(
    addr: IpAddr,
    rp_ports: &[u16],
    mut rp_file: RpPairingFile,
) -> Result<RemotePairingTunnel, (String, String)> {
    let mut connected: Option<(u16, TcpStream)> = None;
    let mut last_connect_err = String::new();

    for &port in rp_ports {
        let sock_addr = SocketAddr::new(addr, port);
        match timeout(Duration::from_secs(3), TcpStream::connect(sock_addr)).await {
            Ok(Ok(stream)) => {
                connected = Some((port, stream));
                break;
            }
            Ok(Err(err)) => {
                last_connect_err = format!("{sock_addr}: {err}");
            }
            Err(_) => {
                last_connect_err = format!("{sock_addr}: timed out");
            }
        }
    }

    let (rp_port, ctrl_stream) = match connected {
        Some(v) => v,
        None => {
            return Err((
                "VPN_OFF".to_string(),
                format!(
                    "Cannot reach Remote Pairing service on {addr} ({last_connect_err}). Ensure LocalDevVPN is ON, Wi-Fi is connected, and try rebooting iPhone if port drifted."
                ),
            ));
        }
    };

    let mut rp_client = RemotePairingClient::new(RpPairingSocket::new(ctrl_stream), "LayLoc-LocalTunnel");

    match timeout(Duration::from_secs(6), rp_client.attempt_pair_verify()).await {
        Ok(Ok(_)) => {}
        Ok(Err(err)) => {
            return Err((
                "RP_HANDSHAKE_FAILED".to_string(),
                format!("Remote Pairing handshake failed on {addr}:{rp_port} ({err})."),
            ));
        }
        Err(_) => {
            return Err((
                "TIMEOUT".to_string(),
                format!("Timed out during Remote Pairing handshake on {addr}:{rp_port}."),
            ));
        }
    }

    match timeout(Duration::from_secs(6), rp_client.validate_pairing(&mut rp_file)).await {
        Ok(Ok(())) => {}
        Ok(Err(IdeviceError::RemotePairing(RemotePairingError::PairVerifyFailed))) => {
            return Err((
                "RP_PAIR_VERIFY_FAILED".to_string(),
                "Remote Pairing verification failed — regenerate an .rppairing file with idevice_pair and re-import it.".to_string(),
            ));
        }
        Ok(Err(err)) => {
            return Err((
                "RP_PAIR_VERIFY_FAILED".to_string(),
                format!("Remote Pairing verification error: {err}"),
            ));
        }
        Err(_) => {
            return Err((
                "TIMEOUT".to_string(),
                "Timed out verifying Remote Pairing credentials.".to_string(),
            ));
        }
    }

    let tunnel_port = match timeout(Duration::from_secs(6), rp_client.create_tcp_listener()).await {
        Ok(Ok(p)) => p,
        Ok(Err(err)) => {
            return Err((
                "RP_LISTENER_FAILED".to_string(),
                format!("Remote Pairing create_tcp_listener failed: {err}"),
            ));
        }
        Err(_) => {
            return Err((
                "TIMEOUT".to_string(),
                "Timed out creating Remote Pairing TCP tunnel listener.".to_string(),
            ));
        }
    };

    let tunnel_addr = SocketAddr::new(addr, tunnel_port);
    let tunnel_stream = match timeout(Duration::from_secs(5), TcpStream::connect(tunnel_addr)).await {
        Ok(Ok(s)) => s,
        Ok(Err(err)) => {
            return Err((
                "RP_TUNNEL_CONNECT_FAILED".to_string(),
                format!("Failed connecting to Remote Pairing tunnel port {tunnel_addr}: {err}"),
            ));
        }
        Err(_) => {
            return Err((
                "TIMEOUT".to_string(),
                format!("Timed out connecting to Remote Pairing tunnel port {tunnel_addr}."),
            ));
        }
    };

    let cd_tunnel = match timeout(
        Duration::from_secs(8),
        connect_tls_psk_tunnel_native(tunnel_stream, rp_client.encryption_key()),
    )
    .await
    {
        Ok(Ok(t)) => t,
        Ok(Err(err)) => {
            return Err((
                "RP_CDTUNNEL_FAILED".to_string(),
                format!("TLS-PSK CDTunnel handshake failed: {err}"),
            ));
        }
        Err(_) => {
            return Err((
                "TIMEOUT".to_string(),
                "Timed out establishing TLS-PSK CDTunnel.".to_string(),
            ));
        }
    };

    let our_ip = cd_tunnel
        .info
        .client_address
        .parse::<IpAddr>()
        .map_err(|e| ("TUNNEL_ERROR".to_string(), format!("Invalid tunnel client IP: {e}")))?;
    let their_ip = cd_tunnel
        .info
        .server_address
        .parse::<IpAddr>()
        .map_err(|e| ("TUNNEL_ERROR".to_string(), format!("Invalid tunnel server IP: {e}")))?;
    let rsd_port = cd_tunnel.info.server_rsd_port;
    let mtu = cd_tunnel.info.mtu as usize;
    let stream: Box<dyn ReadWrite> = Box::new(cd_tunnel.into_inner());
    let mut adapter = Adapter::new(Box::new(stream), our_ip, their_ip);
    adapter.set_mss(mtu.saturating_sub(60));

    Ok(RemotePairingTunnel {
        rp_client,
        adapter,
        rsd_port,
        rp_port,
    })
}

async fn probe_dvt_over_adapter(adapter: Adapter, rsd_port: u16) -> Result<(), (String, String)> {
    timeout(Duration::from_secs(12), async move {
        let mut adapter = adapter.to_async_handle();
        let stream = adapter.connect(rsd_port).await.map_err(|err| {
            (
                "RSD_CONNECT_FAILED".to_string(),
                format!("RSD tunnel connect failed: {err}"),
            )
        })?;
        let mut handshake = RsdHandshake::new(stream).await.map_err(|err| {
            (
                "RSD_HANDSHAKE_FAILED".to_string(),
                format!("RSD handshake failed: {err}"),
            )
        })?;
        let mut remote = RemoteServerClient::connect_rsd(&mut adapter, &mut handshake)
            .await
            .map_err(|err| {
                (
                    "DVT_CONNECT_FAILED".to_string(),
                    format!(
                        "DVT RemoteServer connect failed (ensure Developer Mode is ON and Personalized Developer Disk Image is mounted): {err}"
                    ),
                )
            })?;
        remote.read_message(0).await.map_err(|err| {
            (
                "DVT_HELLO_FAILED".to_string(),
                format!("DVT initial handshake failed: {err}"),
            )
        })?;
        LocationSimulationClient::new(&mut remote).await.map_err(|err| {
            (
                "DVT_CHANNEL_FAILED".to_string(),
                format!("Failed to open LocationSimulation channel: {err}"),
            )
        })?;
        Ok(())
    })
    .await
    .map_err(|_| {
        (
            "TIMEOUT".to_string(),
            "Timed out opening RSD / DVT LocationSimulation channel.".to_string(),
        )
    })?
}

async fn run_dvt_session_loop(
    adapter: Adapter,
    rsd_port: u16,
    mode: String,
    initial_lat: f64,
    initial_lon: f64,
    init_tx: oneshot::Sender<Result<String, (String, String)>>,
    mut cmd_rx: mpsc::Receiver<SessionCommand>,
    _rp_keepalive: Option<RemotePairingClient<RpPairingSocket<TcpStream>>>,
) {
    let mut adapter = adapter.to_async_handle();
    let stream = match adapter.connect(rsd_port).await {
        Ok(s) => s,
        Err(err) => {
            let _ = init_tx.send(Err((
                "RSD_CONNECT_FAILED".to_string(),
                format!("RSD port connect failed: {err}"),
            )));
            return;
        }
    };
    let mut handshake = match RsdHandshake::new(stream).await {
        Ok(h) => h,
        Err(err) => {
            let _ = init_tx.send(Err((
                "RSD_HANDSHAKE_FAILED".to_string(),
                format!("RSD handshake failed: {err}"),
            )));
            return;
        }
    };
    let mut remote = match RemoteServerClient::connect_rsd(&mut adapter, &mut handshake).await {
        Ok(r) => r,
        Err(err) => {
            let _ = init_tx.send(Err((
                "DVT_CONNECT_FAILED".to_string(),
                format!(
                    "DVT connect failed (check Developer Mode and ensure Personalized Developer Disk Image is mounted): {err}"
                ),
            )));
            return;
        }
    };
    if let Err(err) = remote.read_message(0).await {
        let _ = init_tx.send(Err((
            "DVT_HELLO_FAILED".to_string(),
            format!("DVT handshake read failed: {err}"),
        )));
        return;
    }
    let mut ls_client = match LocationSimulationClient::new(&mut remote).await {
        Ok(c) => c,
        Err(err) => {
            let _ = init_tx.send(Err((
                "DVT_CHANNEL_FAILED".to_string(),
                format!("LocationSimulation channel open failed: {err}"),
            )));
            return;
        }
    };

    if let Err(err) = ls_client.set(initial_lat, initial_lon).await {
        let _ = init_tx.send(Err((
            "SET_FAILED".to_string(),
            format!("LocationSimulation set failed: {err}"),
        )));
        return;
    }

    let _ = init_tx.send(Ok(mode));

    let mut current_lat = initial_lat;
    let mut current_lon = initial_lon;
    let mut keepalive = interval(Duration::from_secs(5));
    keepalive.tick().await;

    loop {
        tokio::select! {
            _ = keepalive.tick() => {
                if ls_client.set(current_lat, current_lon).await.is_err() {
                    break;
                }
            }
            maybe_cmd = cmd_rx.recv() => {
                match maybe_cmd {
                    Some(SessionCommand::Update { latitude, longitude, reply }) => {
                        current_lat = latitude;
                        current_lon = longitude;
                        match ls_client.set(latitude, longitude).await {
                            Ok(()) => { let _ = reply.send(Ok(())); }
                            Err(err) => {
                                let _ = reply.send(Err(format!("Location update failed: {err}")));
                                break;
                            }
                        }
                    }
                    Some(SessionCommand::Stop { reply }) => {
                        let res = ls_client.clear().await.map_err(|e| format!("Location clear failed: {e}"));
                        let _ = reply.send(res);
                        break;
                    }
                    None => {
                        let _ = ls_client.clear().await;
                        break;
                    }
                }
            }
        }
    }
}

async fn probe_async(host_spec: String, parsed: ParsedPairing) -> Value {
    let (addr, rp_ports) = match parse_host_target(&host_spec) {
        Ok(v) => v,
        Err(msg) => {
            return json!({
                "ok": false,
                "code": "INVALID_HOST",
                "error": msg,
            });
        }
    };

    let mut rp_error: Option<(String, String)> = None;
    if let Some(rp_file) = parsed.rp.clone() {
        match Box::pin(connect_remote_pairing_tunnel(addr, &rp_ports, rp_file)).await {
            Ok(tun) => {
                let rp_port = tun.rp_port;
                let _rp_keepalive = tun.rp_client;
                match Box::pin(probe_dvt_over_adapter(tun.adapter, tun.rsd_port)).await {
                    Ok(()) => {
                        return json!({
                            "ok": true,
                            "mode": "remote_pairing_dvt",
                            "code": "OK",
                            "detail": format!("LocalDevVPN ({addr}:{rp_port}) + RemotePairing DVT LocationSimulation ready"),
                        });
                    }
                    Err((code, err)) => {
                        return json!({
                            "ok": false,
                            "code": code,
                            "error": err,
                        });
                    }
                }
            }
            Err((code, msg)) => {
                if code == "RP_PAIR_VERIFY_FAILED" || parsed.lockdown.is_none() {
                    return json!({
                        "ok": false,
                        "code": code,
                        "error": msg,
                    });
                }
                rp_error = Some((code, msg));
            }
        }
    }

    let lockdown_file = match parsed.lockdown {
        Some(pf) => pf,
        None => {
            let (code, err) = rp_error.unwrap_or_else(|| {
                (
                    "INVALID_PAIRING".to_string(),
                    "No usable pairing record.".to_string(),
                )
            });
            return json!({"ok": false, "code": code, "error": err});
        }
    };

    let provider = build_provider(addr, lockdown_file);

    if let Err((code, msg)) = check_lockdown_tcp(addr).await {
        let combined = if let Some((_, rp_msg)) = rp_error {
            format!("{rp_msg} | Lockdown fallback: {msg}")
        } else {
            msg
        };
        return json!({
            "ok": false,
            "code": code,
            "error": combined,
        });
    }

    match timeout(Duration::from_secs(12), Box::pin(CoreDeviceProxy::connect(&provider))).await {
        Ok(Ok(proxy)) => {
            let rsd_port = proxy.tunnel_info().server_rsd_port;
            let adapter = match proxy.create_software_tunnel() {
                Ok(a) => a,
                Err(err) => {
                    return json!({
                        "ok": false,
                        "code": "TUNNEL_ERROR",
                        "error": format!("CoreDeviceProxy software tunnel failed: {err}"),
                    });
                }
            };
            match Box::pin(probe_dvt_over_adapter(adapter, rsd_port)).await {
                Ok(()) => json!({
                    "ok": true,
                    "mode": "dvt_rsd",
                    "code": "OK",
                    "detail": format!("LocalDevVPN ({addr}) + CoreDeviceProxy DVT LocationSimulation ready"),
                }),
                Err((code, err)) => json!({
                    "ok": false,
                    "code": code,
                    "error": err,
                }),
            }
        }
        Ok(Err(proxy_err)) => {
            match timeout(Duration::from_secs(8), Box::pin(LocationSimulationService::connect(&provider))).await {
                Ok(Ok(_legacy)) => json!({
                    "ok": true,
                    "mode": "legacy_lockdown",
                    "code": "OK",
                    "detail": format!("LocalDevVPN ({addr}) + iOS 16 com.apple.dt.simulatelocation ready"),
                }),
                Ok(Err(legacy_err)) => json!({
                    "ok": false,
                    "code": "SERVICE_UNAVAILABLE",
                    "error": format!(
                        "Lockdown probe failed (CoreDeviceProxy: {proxy_err}; legacy simulatelocation: {legacy_err}). On iOS 26.4+/27, Apple blocks Lockdown port 62078 over LocalDevVPN — import an .rppairing (Remote Pairing) file instead."
                    ),
                }),
                Err(_) => json!({
                    "ok": false,
                    "code": "TIMEOUT",
                    "error": format!("Timed out probing iOS Developer location service (CoreDeviceProxy failed: {proxy_err})."),
                }),
            }
        }
        Err(_) => json!({
            "ok": false,
            "code": "TIMEOUT",
            "error": "Timed out connecting to CoreDeviceProxy over LocalDevVPN.",
        }),
    }
}

async fn run_session_loop(
    host_spec: String,
    parsed: ParsedPairing,
    initial_lat: f64,
    initial_lon: f64,
    init_tx: oneshot::Sender<Result<String, (String, String)>>,
    mut cmd_rx: mpsc::Receiver<SessionCommand>,
) {
    let (addr, rp_ports) = match parse_host_target(&host_spec) {
        Ok(v) => v,
        Err(msg) => {
            let _ = init_tx.send(Err(("INVALID_HOST".to_string(), msg)));
            return;
        }
    };

    let mut rp_error: Option<(String, String)> = None;
    if let Some(rp_file) = parsed.rp.clone() {
        match Box::pin(connect_remote_pairing_tunnel(addr, &rp_ports, rp_file)).await {
            Ok(tun) => {
                Box::pin(run_dvt_session_loop(
                    tun.adapter,
                    tun.rsd_port,
                    "remote_pairing_dvt".to_string(),
                    initial_lat,
                    initial_lon,
                    init_tx,
                    cmd_rx,
                    Some(tun.rp_client),
                ))
                .await;
                return;
            }
            Err((code, msg)) => {
                if code == "RP_PAIR_VERIFY_FAILED" || parsed.lockdown.is_none() {
                    let _ = init_tx.send(Err((code, msg)));
                    return;
                }
                rp_error = Some((code, msg));
            }
        }
    }

    let lockdown_file = match parsed.lockdown {
        Some(pf) => pf,
        None => {
            let err_tuple = rp_error.unwrap_or_else(|| {
                (
                    "INVALID_PAIRING".to_string(),
                    "No usable pairing record.".to_string(),
                )
            });
            let _ = init_tx.send(Err(err_tuple));
            return;
        }
    };

    let provider = build_provider(addr, lockdown_file);

    if let Err((code, msg)) = check_lockdown_tcp(addr).await {
        let combined = if let Some((_, rp_msg)) = rp_error {
            format!("{rp_msg} | Lockdown fallback: {msg}")
        } else {
            msg
        };
        let _ = init_tx.send(Err((code, combined)));
        return;
    }

    match timeout(Duration::from_secs(12), Box::pin(CoreDeviceProxy::connect(&provider))).await {
        Ok(Ok(proxy)) => {
            let rsd_port = proxy.tunnel_info().server_rsd_port;
            let adapter = match proxy.create_software_tunnel() {
                Ok(a) => a,
                Err(err) => {
                    let _ = init_tx.send(Err((
                        "TUNNEL_ERROR".to_string(),
                        format!("Software tunnel init failed: {err}"),
                    )));
                    return;
                }
            };
            Box::pin(run_dvt_session_loop(
                adapter,
                rsd_port,
                "dvt_rsd".to_string(),
                initial_lat,
                initial_lon,
                init_tx,
                cmd_rx,
                None,
            ))
            .await;
            return;
        }
        Ok(Err(proxy_err)) => {
            match timeout(Duration::from_secs(10), Box::pin(LocationSimulationService::connect(&provider))).await {
                Ok(Ok(mut legacy_client)) => {
                    let lat_s = format!("{initial_lat:.7}");
                    let lon_s = format!("{initial_lon:.7}");
                    if let Err(err) = legacy_client.set(&lat_s, &lon_s).await {
                        let _ = init_tx.send(Err((
                            "LEGACY_SET_FAILED".to_string(),
                            format!("Legacy simulatelocation set failed: {err}"),
                        )));
                        return;
                    }

                    let _ = init_tx.send(Ok("legacy_lockdown".to_string()));
                    while let Some(cmd) = cmd_rx.recv().await {
                        match cmd {
                            SessionCommand::Update { latitude, longitude, reply } => {
                                let ls = format!("{latitude:.7}");
                                let ns = format!("{longitude:.7}");
                                match legacy_client.set(&ls, &ns).await {
                                    Ok(()) => { let _ = reply.send(Ok(())); }
                                    Err(err) => {
                                        let _ = reply.send(Err(format!("Legacy location update failed: {err}")));
                                        break;
                                    }
                                }
                            }
                            SessionCommand::Stop { reply } => {
                                let res = legacy_client.clear().await.map_err(|e| format!("Legacy clear failed: {e}"));
                                let _ = reply.send(res);
                                break;
                            }
                        }
                    }
                }
                Ok(Err(legacy_err)) => {
                    let _ = init_tx.send(Err((
                        "SERVICE_UNAVAILABLE".to_string(),
                        format!(
                            "Lockdown connection failed (CoreDeviceProxy: {proxy_err}; legacy simulatelocation: {legacy_err}). On iOS 26.4+/27, Apple blocks Lockdown port 62078 over LocalDevVPN — import an .rppairing (Remote Pairing) file instead."
                        ),
                    )));
                }
                Err(_) => {
                    let _ = init_tx.send(Err((
                        "TIMEOUT".to_string(),
                        format!(
                            "Timed out establishing on-device tunnel over LocalDevVPN (CoreDeviceProxy failed: {proxy_err})."
                        ),
                    )));
                }
            }
        }
        Err(_) => {
            let _ = init_tx.send(Err((
                "TIMEOUT".to_string(),
                "Timed out connecting to CoreDeviceProxy over LocalDevVPN.".to_string(),
            )));
        }
    }
}

#[no_mangle]
pub extern "C" fn layloc_tunnel_validate_pairing(bytes: *const u8, len: usize) -> *mut c_char {
    ffi_json_guard(|| match parse_pairing_bytes(bytes, len) {
        Ok(parsed) => json!({
            "ok": true,
            "mode": parsed.kind_label(),
            "udid": parsed.udid(),
            "identifier": parsed.identifier(),
            "host_id": parsed.host_id(),
            "system_buid": parsed.system_buid(),
        }),
        Err(err) => json!({
            "ok": false,
            "code": "INVALID_PAIRING",
            "error": err,
        }),
    })
}

#[no_mangle]
pub extern "C" fn layloc_tunnel_probe(host_ip: *const c_char, bytes: *const u8, len: usize) -> *mut c_char {
    ffi_json_guard(|| {
        let host = match parse_host_ip(host_ip) {
            Ok(h) => h,
            Err(err) => return json!({"ok": false, "code": "INVALID_HOST", "error": err}),
        };
        let pairing = match parse_pairing_bytes(bytes, len) {
            Ok(p) => p,
            Err(err) => return json!({"ok": false, "code": "INVALID_PAIRING", "error": err}),
        };
        let handle = match std::thread::Builder::new()
            .name("layloc-tunnel-probe".to_string())
            .stack_size(4 * 1024 * 1024)
            .spawn(move || {
                std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    runtime().block_on(Box::pin(probe_async(host, pairing)))
                }))
            }) {
            Ok(h) => h,
            Err(err) => {
                return json!({
                    "ok": false,
                    "code": "THREAD_SPAWN_FAILED",
                    "error": format!("Failed to spawn tunnel probe thread: {err}"),
                });
            }
        };
        match handle.join() {
            Ok(Ok(val)) => val,
            Ok(Err(payload)) => json!({
                "ok": false,
                "code": "NATIVE_PANIC",
                "error": format!("Native tunnel panicked: {}", panic_payload_message(payload)),
            }),
            Err(_) => json!({
                "ok": false,
                "code": "PROBE_ABORTED",
                "error": "Tunnel probe worker thread aborted unexpectedly.",
            }),
        }
    })
}

#[no_mangle]
pub extern "C" fn layloc_tunnel_start_or_update(
    host_ip: *const c_char,
    bytes: *const u8,
    len: usize,
    latitude: f64,
    longitude: f64,
) -> *mut c_char {
    ffi_json_guard(|| {
        let host = match parse_host_ip(host_ip) {
            Ok(h) => h,
            Err(err) => return json!({"ok": false, "code": "INVALID_HOST", "error": err}),
        };
        let (addr, _rp_ports) = match parse_host_target(&host) {
            Ok(v) => v,
            Err(err) => return json!({"ok": false, "code": "INVALID_HOST", "error": err}),
        };

        let existing = {
            let mut guard = active_session().lock().unwrap_or_else(|e| e.into_inner());
            if let Some(sess) = guard.as_ref() {
                if sess.addr == addr {
                    Some((sess.cmd_tx.clone(), sess.mode.clone()))
                } else {
                    let old = guard.take();
                    drop(old);
                    None
                }
            } else {
                None
            }
        };

        if let Some((tx, mode)) = existing {
            let updated = runtime().block_on(async move {
                let (reply_tx, reply_rx) = oneshot::channel();
                if tx
                    .send(SessionCommand::Update {
                        latitude,
                        longitude,
                        reply: reply_tx,
                    })
                    .await
                    .is_err()
                {
                    return None;
                }
                match timeout(Duration::from_secs(10), reply_rx).await {
                    Ok(Ok(res)) => Some(res),
                    _ => Some(Err("Location update timed out".to_string())),
                }
            });

            match updated {
                Some(Ok(())) => {
                    return json!({
                        "ok": true,
                        "mode": mode,
                        "code": "OK",
                    });
                }
                Some(Err(_)) | None => {
                    let mut guard = active_session().lock().unwrap_or_else(|e| e.into_inner());
                    *guard = None;
                }
            }
        }

        let pairing = match parse_pairing_bytes(bytes, len) {
            Ok(p) => p,
            Err(err) => return json!({"ok": false, "code": "INVALID_PAIRING", "error": err}),
        };

        let (init_tx, init_rx) = oneshot::channel();
        let (cmd_tx, cmd_rx) = mpsc::channel(32);
        let host_clone = host.clone();
        if let Err(err) = std::thread::Builder::new()
            .name("layloc-tunnel-session".to_string())
            .stack_size(4 * 1024 * 1024)
            .spawn(move || {
                let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    runtime().block_on(run_session_loop(
                        host_clone,
                        pairing,
                        latitude,
                        longitude,
                        init_tx,
                        cmd_rx,
                    ));
                }));
            })
        {
            return json!({
                "ok": false,
                "code": "THREAD_SPAWN_FAILED",
                "error": format!("Failed to spawn tunnel session thread: {err}"),
            });
        }

        match runtime().block_on(async move { timeout(Duration::from_secs(25), init_rx).await }) {
            Ok(Ok(Ok(mode))) => {
                let mut guard = active_session().lock().unwrap_or_else(|e| e.into_inner());
                *guard = Some(ActiveSession {
                    addr,
                    mode: mode.clone(),
                    cmd_tx,
                });
                json!({
                    "ok": true,
                    "mode": mode,
                    "code": "OK",
                })
            }
            Ok(Ok(Err((code, err)))) => json!({
                "ok": false,
                "code": code,
                "error": err,
            }),
            Ok(Err(_)) => json!({
                "ok": false,
                "code": "SESSION_ABORTED",
                "error": "Tunnel background task terminated unexpectedly.",
            }),
            Err(_) => json!({
                "ok": false,
                "code": "TIMEOUT",
                "error": "Timed out starting on-device location tunnel.",
            }),
        }
    })
}

#[no_mangle]
pub extern "C" fn layloc_tunnel_stop_and_clear() -> *mut c_char {
    ffi_json_guard(|| {
        let taken = {
            let mut guard = active_session().lock().unwrap_or_else(|e| e.into_inner());
            guard.take()
        };

        if let Some(sess) = taken {
            let res = runtime().block_on(async move {
                let (reply_tx, reply_rx) = oneshot::channel();
                if sess.cmd_tx.send(SessionCommand::Stop { reply: reply_tx }).await.is_err() {
                    return Ok(());
                }
                match timeout(Duration::from_secs(6), reply_rx).await {
                    Ok(Ok(inner)) => inner,
                    Ok(Err(_)) => Ok(()),
                    Err(_) => Err("Timed out clearing simulated location".to_string()),
                }
            });
            return match res {
                Ok(()) => json!({"ok": true, "code": "OK"}),
                Err(err) => json!({"ok": false, "code": "STOP_FAILED", "error": err}),
            };
        }

        json!({"ok": true, "code": "OK"})
    })
}

#[no_mangle]
pub extern "C" fn layloc_tunnel_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            let _ = CString::from_raw(ptr);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    unsafe fn take_c_json(ptr: *mut c_char) -> Value {
        assert!(!ptr.is_null());
        let text = CStr::from_ptr(ptr).to_str().expect("valid UTF-8 JSON").to_owned();
        layloc_tunnel_free_string(ptr);
        serde_json::from_str(&text).expect("valid JSON output")
    }

    #[test]
    fn block_on_timeout_from_non_tokio_thread_does_not_panic() {
        let handle = std::thread::spawn(|| {
            let (_tx, rx) = oneshot::channel::<()>();
            runtime().block_on(async move { timeout(Duration::from_millis(50), rx).await })
        });
        let result = handle.join().expect("thread should not panic");
        assert!(result.is_err(), "expected Elapsed timeout error");
    }

    #[test]
    fn ffi_json_guard_catches_panic_and_returns_error_json() {
        let ptr = ffi_json_guard(|| panic!("synthetic test panic"));
        let parsed = unsafe { take_c_json(ptr) };
        assert_eq!(parsed["ok"], Value::Bool(false));
        assert_eq!(parsed["code"], Value::String("NATIVE_PANIC".to_string()));
        assert!(
            parsed["error"]
                .as_str()
                .unwrap_or_default()
                .contains("synthetic test panic")
        );
    }

    #[test]
    fn validate_pairing_rejects_empty_and_invalid_bytes() {
        let empty_ptr = layloc_tunnel_validate_pairing(std::ptr::null(), 0);
        let empty_json = unsafe { take_c_json(empty_ptr) };
        assert_eq!(empty_json["ok"], Value::Bool(false));
        assert_eq!(empty_json["code"], Value::String("INVALID_PAIRING".to_string()));

        let bogus = b"not-a-plist";
        let bad_ptr = layloc_tunnel_validate_pairing(bogus.as_ptr(), bogus.len());
        let bad_json = unsafe { take_c_json(bad_ptr) };
        assert_eq!(bad_json["ok"], Value::Bool(false));
        assert_eq!(bad_json["code"], Value::String("INVALID_PAIRING".to_string()));
    }

    #[test]
    fn validate_pairing_accepts_generated_rppairing_plist() {
        let rp = RpPairingFile::generate("LayLoc-Test");
        let expected_id = rp.identifier.clone();
        let bytes = rp.to_bytes();

        let ptr = layloc_tunnel_validate_pairing(bytes.as_ptr(), bytes.len());
        let parsed = unsafe { take_c_json(ptr) };
        assert_eq!(parsed["ok"], Value::Bool(true));
        assert_eq!(parsed["mode"], Value::String("remote_pairing".to_string()));
        assert_eq!(parsed["identifier"], Value::String(expected_id));
    }

    #[test]
    fn parse_host_target_parses_default_single_and_multi_ports() {
        let (addr1, ports1) = parse_host_target("10.7.0.1").unwrap();
        assert_eq!(addr1, "10.7.0.1".parse::<IpAddr>().unwrap());
        assert_eq!(ports1, vec![49152]);

        let (addr2, ports2) = parse_host_target("10.7.0.1:51234").unwrap();
        assert_eq!(addr2, "10.7.0.1".parse::<IpAddr>().unwrap());
        assert_eq!(ports2, vec![51234, 49152]);

        let (addr3, ports3) = parse_host_target("10.7.0.1:51234, 49152, 51234").unwrap();
        assert_eq!(addr3, "10.7.0.1".parse::<IpAddr>().unwrap());
        assert_eq!(ports3, vec![51234, 49152]);
    }

    #[test]
    fn probe_from_small_stack_thread_does_not_overflow() {
        let rp = RpPairingFile::generate("LayLoc-SmallStack-Test");
        let bytes = rp.to_bytes();

        let handle = std::thread::Builder::new()
            .name("small-stack-probe-caller".to_string())
            .stack_size(256 * 1024)
            .spawn(move || {
                let host = CString::new("127.0.0.1:1").unwrap();
                let ptr = layloc_tunnel_probe(host.as_ptr(), bytes.as_ptr(), bytes.len());
                unsafe { take_c_json(ptr) }
            })
            .expect("spawn small-stack caller thread");

        let parsed = handle.join().expect("small-stack probe caller should not overflow");
        assert_eq!(parsed["ok"], Value::Bool(false));
        assert_eq!(parsed["code"], Value::String("VPN_OFF".to_string()));
    }
}
