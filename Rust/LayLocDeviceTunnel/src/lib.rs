use std::{
    ffi::{CStr, CString, c_char},
    net::{IpAddr, SocketAddr},
    sync::{Mutex, OnceLock},
    time::Duration,
};

use idevice::{
    IdeviceService, RsdService,
    core_device_proxy::CoreDeviceProxy,
    dvt::{location_simulation::LocationSimulationClient, remote_server::RemoteServerClient},
    pairing_file::PairingFile,
    provider::TcpProvider,
    rsd::RsdHandshake,
    services::simulate_location::LocationSimulationService,
};
use serde_json::{Value, json};
use tokio::{
    net::TcpStream,
    runtime::Runtime,
    sync::{mpsc, oneshot},
    time::{interval, timeout},
};

const LOCKDOWN_PORT: u16 = 62078;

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
    host_ip: String,
    cmd_tx: mpsc::Sender<SessionCommand>,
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

fn parse_pairing_bytes(bytes: *const u8, len: usize) -> Result<PairingFile, String> {
    if bytes.is_null() || len == 0 || len > 4_000_000 {
        return Err("Pairing file is empty or exceeds size limit.".to_string());
    }
    let slice = unsafe { std::slice::from_raw_parts(bytes, len) };
    PairingFile::from_bytes(slice).map_err(|e| format!("Invalid pairing file: {e}"))
}

fn build_provider(host_ip: &str, pairing_file: PairingFile) -> Result<(IpAddr, TcpProvider), String> {
    let addr: IpAddr = host_ip
        .parse()
        .map_err(|e| format!("Invalid tunnel host IP '{host_ip}': {e}"))?;
    let provider = TcpProvider {
        addr,
        scope_id: None,
        pairing_file,
        label: "LayLoc-LocalTunnel".to_string(),
    };
    Ok((addr, provider))
}

async fn check_lockdown_tcp(addr: IpAddr) -> Result<(), (String, String)> {
    let sock_addr = SocketAddr::new(addr, LOCKDOWN_PORT);
    match timeout(Duration::from_secs(3), TcpStream::connect(sock_addr)).await {
        Ok(Ok(_stream)) => Ok(()),
        Ok(Err(err)) => Err((
            "VPN_OFF".to_string(),
            format!("Cannot reach {sock_addr} ({err}). Please turn on LocalDevVPN / StosVPN."),
        )),
        Err(_) => Err((
            "VPN_OFF".to_string(),
            format!("Timed out reaching {sock_addr}. Please turn on LocalDevVPN / StosVPN."),
        )),
    }
}

async fn probe_async(host_ip: String, pairing_file: PairingFile) -> Value {
    let (addr, provider) = match build_provider(&host_ip, pairing_file) {
        Ok(v) => v,
        Err(msg) => {
            return json!({
                "ok": false,
                "code": "INVALID_HOST",
                "error": msg,
            });
        }
    };

    if let Err((code, msg)) = check_lockdown_tcp(addr).await {
        return json!({
            "ok": false,
            "code": code,
            "error": msg,
        });
    }

    match timeout(Duration::from_secs(12), CoreDeviceProxy::connect(&provider)).await {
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
            let mut adapter = adapter.to_async_handle();
            let stream = match adapter.connect(rsd_port).await {
                Ok(s) => s,
                Err(err) => {
                    return json!({
                        "ok": false,
                        "code": "RSD_CONNECT_FAILED",
                        "error": format!("RSD tunnel connect failed: {err}"),
                    });
                }
            };
            let mut handshake = match RsdHandshake::new(stream).await {
                Ok(h) => h,
                Err(err) => {
                    return json!({
                        "ok": false,
                        "code": "RSD_HANDSHAKE_FAILED",
                        "error": format!("RSD handshake failed: {err}"),
                    });
                }
            };
            let mut remote = match RemoteServerClient::connect_rsd(&mut adapter, &mut handshake).await {
                Ok(r) => r,
                Err(err) => {
                    return json!({
                        "ok": false,
                        "code": "DVT_CONNECT_FAILED",
                        "error": format!("DVT RemoteServer connect failed (ensure Developer Mode is ON): {err}"),
                    });
                }
            };
            if let Err(err) = remote.read_message(0).await {
                return json!({
                    "ok": false,
                    "code": "DVT_HELLO_FAILED",
                    "error": format!("DVT initial handshake failed: {err}"),
                });
            }
            match LocationSimulationClient::new(&mut remote).await {
                Ok(_) => json!({
                    "ok": true,
                    "mode": "dvt_rsd",
                    "code": "OK",
                    "detail": format!("LocalDevVPN ({host_ip}) + CoreDeviceProxy DVT LocationSimulation ready"),
                }),
                Err(err) => json!({
                    "ok": false,
                    "code": "DVT_CHANNEL_FAILED",
                    "error": format!("Failed to open LocationSimulation channel: {err}"),
                }),
            }
        }
        Ok(Err(_proxy_err)) => match timeout(Duration::from_secs(8), LocationSimulationService::connect(&provider)).await {
            Ok(Ok(_legacy)) => json!({
                "ok": true,
                "mode": "legacy_lockdown",
                "code": "OK",
                "detail": format!("LocalDevVPN ({host_ip}) + iOS 16 com.apple.dt.simulatelocation ready"),
            }),
            Ok(Err(err)) => json!({
                "ok": false,
                "code": "SERVICE_UNAVAILABLE",
                "error": format!("Could not connect to CoreDeviceProxy or simulatelocation ({err}). Check pairing file & Developer Mode."),
            }),
            Err(_) => json!({
                "ok": false,
                "code": "TIMEOUT",
                "error": "Timed out probing iOS Developer location service.",
            }),
        },
        Err(_) => json!({
            "ok": false,
            "code": "TIMEOUT",
            "error": "Timed out connecting to CoreDeviceProxy over LocalDevVPN.",
        }),
    }
}

async fn run_session_loop(
    host_ip: String,
    pairing_file: PairingFile,
    initial_lat: f64,
    initial_lon: f64,
    init_tx: oneshot::Sender<Result<String, (String, String)>>,
    mut cmd_rx: mpsc::Receiver<SessionCommand>,
) {
    let (addr, provider) = match build_provider(&host_ip, pairing_file) {
        Ok(v) => v,
        Err(msg) => {
            let _ = init_tx.send(Err(("INVALID_HOST".to_string(), msg)));
            return;
        }
    };

    if let Err(err_tuple) = check_lockdown_tcp(addr).await {
        let _ = init_tx.send(Err(err_tuple));
        return;
    }

    if let Ok(Ok(proxy)) = timeout(Duration::from_secs(12), CoreDeviceProxy::connect(&provider)).await {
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
                    format!("DVT connect failed (check Developer Mode): {err}"),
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

        let _ = init_tx.send(Ok("dvt_rsd".to_string()));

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
        return;
    }

    match timeout(Duration::from_secs(10), LocationSimulationService::connect(&provider)).await {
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
        Ok(Err(err)) => {
            let _ = init_tx.send(Err((
                "SERVICE_UNAVAILABLE".to_string(),
                format!("Failed to connect CoreDeviceProxy or simulatelocation: {err}. Verify pairing file & Developer Mode."),
            )));
        }
        Err(_) => {
            let _ = init_tx.send(Err((
                "TIMEOUT".to_string(),
                "Timed out establishing on-device tunnel over LocalDevVPN.".to_string(),
            )));
        }
    }
}

#[no_mangle]
pub extern "C" fn layloc_tunnel_validate_pairing(bytes: *const u8, len: usize) -> *mut c_char {
    ffi_json_guard(|| match parse_pairing_bytes(bytes, len) {
        Ok(pf) => json!({
            "ok": true,
            "udid": pf.udid,
            "host_id": pf.host_id,
            "system_buid": pf.system_buid,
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
        runtime().block_on(probe_async(host, pairing))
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

        let existing_tx = {
            let mut guard = active_session().lock().unwrap_or_else(|e| e.into_inner());
            if let Some(sess) = guard.as_ref() {
                if sess.host_ip == host {
                    Some(sess.cmd_tx.clone())
                } else {
                    let old = guard.take();
                    drop(old);
                    None
                }
            } else {
                None
            }
        };

        if let Some(tx) = existing_tx {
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
                        "mode": "dvt_rsd",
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

        match runtime().block_on(async move { timeout(Duration::from_secs(18), init_rx).await }) {
            Ok(Ok(Ok(mode))) => {
                let mut guard = active_session().lock().unwrap_or_else(|e| e.into_inner());
                *guard = Some(ActiveSession {
                    host_ip: host,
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
}
