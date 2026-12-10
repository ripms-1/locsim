//! Locsim's narrow C ABI. No pairing credentials or coordinates are logged.
use std::{ffi::{CStr, CString, c_char}, panic::{catch_unwind, AssertUnwindSafe},
    sync::mpsc, thread, time::Duration};
use idevice::{remote_pairing::{RemotePairingClient, RpPairingFile, RpPairingSocket,
    connect_tls_psk_tunnel_native}, rsd::RsdHandshake,
    dvt::{remote_server::RemoteServerClient, remote_server::Channel, message::AuxValue}};
use tokio::{net::TcpStream, time::timeout};
use idevice::{RsdService, ReadWrite, IdeviceError};

struct LocationChannel<'a, R: ReadWrite> { channel: Channel<'a, R> }
impl<'a, R: ReadWrite> LocationChannel<'a, R> {
    async fn new(remote: &'a mut RemoteServerClient<R>) -> Result<Self, IdeviceError> {
        Ok(Self { channel: remote.make_channel("com.apple.instruments.server.services.LocationSimulation").await? })
    }
    async fn set(&mut self, lat: f64, lon: f64) -> Result<(), IdeviceError> {
        self.channel.call_method(Some("simulateLocationWithLatitude:longitude:"),
            Some(vec![AuxValue::archived_value(lat), AuxValue::archived_value(lon)]), true).await?;
        self.channel.read_message().await?;
        Ok(())
    }
    async fn clear(&mut self) -> Result<(), IdeviceError> {
        // This selector is one-way; a sent request does not confirm GPS recovery.
        // Keep the channel alive while Core Location verifies recovery on iOS.
        self.channel.call_method(Some("stopLocationSimulation"), None, false).await
    }
}

type Reply = mpsc::Sender<Result<(), String>>;
enum Command { Set(f64, f64, Reply), Clear(Reply), Disconnect }
pub struct LocsimSession { tx: mpsc::Sender<Command> }
const DEADLINE: Duration = Duration::from_secs(30);

async fn session_worker(pairing: Vec<u8>, address: String, rx: mpsc::Receiver<Command>, ready: Reply) -> Result<(), String> {
    let setup = async {
        let mut record = RpPairingFile::from_bytes(&pairing).map_err(|_| "Invalid remote pairing record. Import a valid RPPairing plist from your Mac.".to_string())?;
        let addr: std::net::SocketAddr = address.parse().map_err(|_| "Invalid tunnel address".to_string())?;
        let stream = TcpStream::connect(addr).await.map_err(|e| format!("Cannot reach local VPN tunnel: {e}"))?;
        let mut pairing = RemotePairingClient::new(RpPairingSocket::new(stream), "Locsim");
        // Verify only. Never silently initiate new pairing with a guessed PIN.
        pairing.attempt_pair_verify().await.map_err(|e| format!("Pairing handshake failed: {e}"))?;
        pairing.validate_pairing(&mut record).await.map_err(|_| "Pairing was rejected. Pair this iPhone with the Mac again and import the new record.".to_string())?;
        let port = pairing.create_tcp_listener().await.map_err(|e| format!("Developer tunnel unavailable: {e}"))?;
        let tunnel_stream = TcpStream::connect(std::net::SocketAddr::new(addr.ip(), port)).await.map_err(|e| e.to_string())?;
        let tunnel = connect_tls_psk_tunnel_native(tunnel_stream, pairing.encryption_key()).await.map_err(|e| format!("Encrypted tunnel failed: {e}"))?;
        let client_ip = tunnel.info.client_address.parse().map_err(|_| "Invalid tunnel client address".to_string())?;
        let server_ip = tunnel.info.server_address.parse().map_err(|_| "Invalid tunnel server address".to_string())?;
        let rsd_port = tunnel.info.server_rsd_port;
        let mtu = usize::from(tunnel.info.mtu);
        if mtu < 128 || rsd_port == 0 { return Err("Invalid developer tunnel parameters".into()); }
        let mut adapter = idevice::tcp::adapter::Adapter::new(Box::new(tunnel.into_inner()), client_ip, server_ip);
        adapter.set_mss(mtu.min(8192) - 60);
        let mut adapter = adapter.to_async_handle();
        let stream = adapter.connect(rsd_port).await.map_err(|e| e.to_string())?;
        let mut handshake = RsdHandshake::new(stream).await.map_err(|e| e.to_string())?;
        let mut remote = RemoteServerClient::connect_rsd(&mut adapter, &mut handshake).await
            .map_err(|e| format!("Developer location service unavailable. Enable Developer Mode and mount the developer image from your Mac: {e}"))?;
        remote.read_message(0).await.map_err(|e| e.to_string())?;
        Ok::<_, String>((adapter, remote))
    };
    let (_adapter, mut remote) = match timeout(DEADLINE, setup).await {
        Ok(Ok(value)) => value,
        Ok(Err(e)) => { let _ = ready.send(Err(e)); return Ok(()); }
        Err(_) => { let _ = ready.send(Err("Connection timed out. Check LocalDevVPN, Wi-Fi, Developer Mode and pairing.".into())); return Ok(()); }
    };
    let mut location = match timeout(DEADLINE, LocationChannel::new(&mut remote)).await {
        Ok(Ok(value)) => value,
        _ => { let _ = ready.send(Err("Cannot open location simulation channel. Mount the developer image and retry.".into())); return Ok(()); }
    };
    if ready.send(Ok(())).is_err() { return Ok(()); }
    // This receiver blocks the dedicated session thread, while Tokio's worker
    // threads continue servicing tunnel traffic and timers.
    while let Ok(command) = rx.recv() {
        let (reply, outcome) = match command {
            Command::Set(lat, lon, reply) => (reply, timeout(DEADLINE, location.set(lat, lon)).await),
            Command::Clear(reply) => (reply, timeout(DEADLINE, location.clear()).await),
            Command::Disconnect => break,
        };
        let result = match outcome {
            Ok(Ok(())) => Ok(()),
            Ok(Err(e)) => Err(format!("Location service failed: {e}")),
            Err(_) => Err("Location request timed out. The reported location is uncertain; reconnect and restore.".into()),
        };
        let failed = result.is_err();
        let _ = reply.send(result);
        // After a timeout the DTX stream may be out of sync. Require reconnect.
        if failed { break; }
    }
    Ok(())
}

fn set_error(out: *mut *mut c_char, message: String) {
    if !out.is_null() {
        let cleaned = message.replace('\0', " ");
        unsafe { *out = CString::new(cleaned).unwrap().into_raw(); }
    }
}
fn ffi_result(out: *mut *mut c_char, action: impl FnOnce() -> Result<(), String>) -> i32 {
    if !out.is_null() { unsafe { *out = std::ptr::null_mut(); } }
    match catch_unwind(AssertUnwindSafe(action)) {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => { set_error(out, e); -1 }
        Err(_) => { set_error(out, "Internal connection error. Reconnect before continuing.".into()); -1 }
    }
}
fn valid_coordinate(lat: f64, lon: f64) -> bool {
    lat.is_finite() && lon.is_finite() && (-90.0..=90.0).contains(&lat) && (-180.0..=180.0).contains(&lon)
}

/// Caller must provide valid pointers and serialize access to the returned session.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn locsim_connect(data: *const u8, len: usize, address: *const c_char, error: *mut *mut c_char) -> *mut LocsimSession {
    let mut session = std::ptr::null_mut();
    ffi_result(error, || {
        if data.is_null() || address.is_null() || len == 0 || len > 1024*1024 { return Err("Invalid pairing data".into()); }
        let pairing = unsafe { std::slice::from_raw_parts(data, len) }.to_vec();
        let address = unsafe { CStr::from_ptr(address) }.to_str().map_err(|_| "Invalid address")?.to_owned();
        let (tx, rx) = mpsc::channel();
        let (ready_tx, ready_rx) = mpsc::channel();
        thread::Builder::new().name("locsim-device".into()).spawn(move || {
            let runtime = tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build();
            match runtime {
                Ok(runtime) => { let _ = runtime.block_on(session_worker(pairing, address, rx, ready_tx)); }
                Err(_) => { let _ = ready_tx.send(Err("Unable to start device connection".into())); }
            }
        }).map_err(|e| e.to_string())?;
        ready_rx.recv_timeout(Duration::from_secs(65)).map_err(|_| "Device connection did not finish")??;
        session = Box::into_raw(Box::new(LocsimSession { tx }));
        Ok(())
    });
    session
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn locsim_set(session: *mut LocsimSession, lat: f64, lon: f64, error: *mut *mut c_char) -> i32 {
    ffi_result(error, || {
        if session.is_null() || !valid_coordinate(lat, lon) { return Err("Invalid session or coordinates".into()); }
        let (tx, rx) = mpsc::channel();
        unsafe { &*session }.tx.send(Command::Set(lat, lon, tx)).map_err(|_| "Connection lost. Reconnect and restore.")?;
        rx.recv_timeout(Duration::from_secs(35)).map_err(|_| "Location result is unknown. Reconnect and restore.")?
    })
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn locsim_clear(session: *mut LocsimSession, error: *mut *mut c_char) -> i32 {
    ffi_result(error, || {
        if session.is_null() { return Err("No device session".into()); }
        let (tx, rx) = mpsc::channel();
        unsafe { &*session }.tx.send(Command::Clear(tx)).map_err(|_| "Connection lost. Reconnect and restore.")?;
        rx.recv_timeout(Duration::from_secs(35)).map_err(|_| "Restoration is unconfirmed. Reconnect and restore again.")?
    })
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn locsim_disconnect(session: *mut LocsimSession) {
    if !session.is_null() { let session = unsafe { Box::from_raw(session) }; let _ = session.tx.send(Command::Disconnect); }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn locsim_string_free(string: *mut c_char) {
    if !string.is_null() { drop(unsafe { CString::from_raw(string) }); }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn coordinates_reject_invalid_values() {
        assert!(valid_coordinate(90., -180.));
        assert!(!valid_coordinate(f64::NAN, 0.));
        assert!(!valid_coordinate(0., f64::INFINITY));
        assert!(!valid_coordinate(91., 0.));
    }
    #[test] fn malformed_pairing_fails_before_network() {
        let pairing = b"not a plist";
        let address = CString::new("127.0.0.1:9").unwrap();
        let mut error = std::ptr::null_mut();
        unsafe {
            let session = locsim_connect(pairing.as_ptr(), pairing.len(), address.as_ptr(), &mut error);
            assert!(session.is_null());
            assert!(!error.is_null());
            assert!(CStr::from_ptr(error).to_str().unwrap().contains("Invalid remote pairing"));
            locsim_string_free(error);
        }
    }
    #[test] fn invalid_input_produces_owned_error() {
        let mut error = std::ptr::null_mut();
        unsafe {
            assert_eq!(locsim_set(std::ptr::null_mut(), 0., 0., &mut error), -1);
            assert!(!error.is_null()); locsim_string_free(error);
        }
    }
}
