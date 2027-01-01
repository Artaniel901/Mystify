//! Spotify Connect receiver/controller and live Jam Dealer listener for Mystify iOS.
//!
//! Opens Spotify's Dealer WebSocket (`wss://dealer.g2.spotify.com`), registers this
//! iPhone as `DeviceType::SMARTPHONE`, publishes live local playback state, merges
//! cluster + Web API device lists, executes outbound transfer/remote control commands,
//! applies inbound commands (including Transfer/Play handoff onto iPhone), and forwards
//! live Spotify Jam dealer updates.

use base64::{engine::general_purpose::STANDARD, Engine};
use futures_util::{SinkExt, StreamExt};
use mystify_core::catalog::{self, Track};
use mystify_core::jam::{self, JamSession, JamUpdate};
use mystify_core::{ApiClient, AuthSession, Pathfinder, SpClient};
use mystify_player::{Player, PlayerCommand, PlayerState, RepeatMode, UpcomingSource};
use protobuf::{Message, MessageField};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::Read;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tokio::sync::{mpsc, watch};
use tokio::time::timeout;
use tokio_tungstenite::{
    tungstenite::{
        handshake::{client::generate_key, derive_accept_key},
        http::HeaderValue,
        protocol::Role,
        Message as Frame,
    },
    WebSocketStream,
};
use uuid::Uuid;

include!(concat!(env!("OUT_DIR"), "/connect/mod.rs"));
use wire::*;

const CONNECT_BASE: &str = "https://spclient.wg.spotify.com/connect-state/v1";
const CLIENT_ID: &str = "65b708073fc0480ea92a077233ca87bd";

type Socket = WebSocketStream<reqwest::Upgraded>;
type ConnResult<T> = Result<T, String>;

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct ConnectDeviceDto {
    pub id: String,
    pub name: String,
    pub kind: String,
    pub volume: f32,
    pub is_active: bool,
    pub is_self: bool,
    pub is_offline: bool,
    pub can_play: bool,
    pub can_be_controlled: bool,
    pub can_transfer: bool,
    pub disable_volume: bool,
    pub brand: String,
    pub model: String,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct RemotePlaybackDto {
    pub active_device_id: String,
    pub active_device_name: String,
    pub context_uri: String,
    pub track_uri: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub image_url: String,
    pub position_ms: u64,
    pub duration_ms: u64,
    pub is_playing: bool,
    pub is_paused: bool,
    pub shuffle: bool,
    pub repeat: String,
    pub timestamp_ms: u64,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct ConnectSnapshotDto {
    pub local_id: String,
    pub device_name: String,
    pub connection_id: String,
    pub connected: bool,
    pub status: String,
    pub active_device_id: String,
    pub active_is_remote: bool,
    pub devices: Vec<ConnectDeviceDto>,
    pub remote_playback: Option<RemotePlaybackDto>,
    pub revision: u64,
    pub error: Option<String>,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct JamStateDto {
    pub active: bool,
    pub session: Option<JamSession>,
    pub invite_url: Option<String>,
    pub is_host: bool,
    pub member_count: usize,
    pub last_reason: Option<String>,
}

enum ControlRequest {
    Refresh,
    Transfer {
        from: String,
        to: String,
        paused: bool,
    },
    Command {
        target: String,
        command: Value,
    },
    Volume {
        target: String,
        raw: u32,
    },
    Shutdown,
}

pub struct ConnectHandle {
    state: watch::Receiver<ConnectSnapshotDto>,
    tx: mpsc::UnboundedSender<ControlRequest>,
    pub jam_state: Arc<Mutex<JamStateDto>>,
}

impl ConnectHandle {
    pub fn spawn(
        rt: &tokio::runtime::Runtime,
        auth: AuthSession,
        api: ApiClient,
        pf: Pathfinder,
        sp: SpClient,
        player: Player,
        local_id: String,
        device_name: String,
        wake: Arc<dyn Fn() + Send + Sync>,
    ) -> Self {
        let initial_snap = ConnectSnapshotDto {
            local_id: local_id.clone(),
            device_name: device_name.clone(),
            status: "Connecting...".to_string(),
            ..Default::default()
        };
        let (view_tx, view_rx) = watch::channel(initial_snap);
        let (cmd_tx, cmd_rx) = mpsc::unbounded_channel();
        let jam_state = Arc::new(Mutex::new(JamStateDto::default()));
        let jam_shared = jam_state.clone();

        rt.spawn(run_loop(
            auth,
            api,
            pf,
            sp,
            player,
            local_id,
            device_name,
            view_tx,
            cmd_rx,
            jam_shared,
            wake,
        ));

        Self {
            state: view_rx,
            tx: cmd_tx,
            jam_state,
        }
    }

    pub fn snapshot(&self) -> ConnectSnapshotDto {
        self.state.borrow().clone()
    }

    pub fn connection_ids(&self) -> (String, Option<String>) {
        let snap = self.state.borrow();
        let conn = (!snap.connection_id.is_empty()).then(|| snap.connection_id.clone());
        (snap.local_id.clone(), conn)
    }

    pub fn refresh(&self) {
        let _ = self.tx.send(ControlRequest::Refresh);
    }

    pub fn transfer(&self, target_id: String, paused: bool) {
        let snap = self.state.borrow().clone();
        let from = if !snap.active_device_id.is_empty() {
            snap.active_device_id
        } else {
            snap.local_id
        };
        let _ = self.tx.send(ControlRequest::Transfer {
            from,
            to: target_id,
            paused,
        });
    }

    pub fn remote_command(&self, target_id: String, command: Value) {
        let _ = self.tx.send(ControlRequest::Command {
            target: target_id,
            command,
        });
    }

    pub fn set_volume(&self, target_id: String, volume: f32) {
        let raw = (volume.clamp(0.0, 1.0) * 65535.0).round() as u32;
        let _ = self.tx.send(ControlRequest::Volume {
            target: target_id,
            raw,
        });
    }

    pub fn shutdown(&self) {
        let _ = self.tx.send(ControlRequest::Shutdown);
    }
}

fn device_kind_str(raw: i32) -> &'static str {
    match raw {
        1 => "computer",
        2 => "tablet",
        3 => "smartphone",
        4 => "speaker",
        5 | 10 => "tv",
        6 => "avr",
        7 => "stb",
        8 | 11 => "audio_dongle",
        9 => "game_console",
        12 | 101 => "automobile",
        13 => "smartwatch",
        14 => "chromebook",
        103 => "home_thing",
        _ => "device",
    }
}

fn web_kind_str(raw: &str) -> &'static str {
    match raw.to_ascii_lowercase().as_str() {
        "computer" => "computer",
        "tablet" => "tablet",
        "smartphone" => "smartphone",
        "speaker" => "speaker",
        "tv" | "castvideo" => "tv",
        "avr" => "avr",
        "stb" => "stb",
        "audiodongle" | "castaudio" => "audio_dongle",
        "gameconsole" => "game_console",
        "automobile" | "carthing" => "automobile",
        "smartwatch" => "smartwatch",
        "chromebook" => "chromebook",
        _ => "device",
    }
}

fn resolve_spotify_image(raw: &str) -> String {
    if let Some(id) = raw.strip_prefix("spotify:image:") {
        format!("https://i.scdn.co/image/{id}")
    } else if raw.starts_with("https://") {
        raw.to_string()
    } else {
        String::new()
    }
}

fn make_device_info(id: &str, name: &str, volume: f32) -> DeviceInfo {
    DeviceInfo {
        name: name.into(),
        device_id: id.into(),
        device_type: DeviceType::SMARTPHONE.into(),
        device_software_version: mystify_core::client::SPOTIFY_DESKTOP_VERSION.into(),
        spirc_version: "3.2.6".into(),
        volume: (volume.clamp(0.0, 1.0) * 65535.0).round() as u32,
        can_play: true,
        is_private_session: false,
        client_id: CLIENT_ID.into(),
        brand: "Apple".into(),
        model: "iPhone".into(),
        license: "premium".into(),
        capabilities: MessageField::some(Capabilities {
            can_be_player: true,
            is_controllable: true,
            is_observable: true,
            volume_steps: 100,
            command_acks: true,
            needs_full_player_state: true,
            supports_playlist_v2: true,
            supports_transfer_command: true,
            supports_command_request: true,
            supports_set_options_command: true,
            supports_gzip_pushes: true,
            supports_ping_request: true,
            supported_types: vec!["audio/track".into(), "audio/episode".into()],
            ..Default::default()
        }),
        ..Default::default()
    }
}

fn is_spotify_item(uri: &str) -> bool {
    let Some((kind, id)) = uri.rsplit_once(':') else {
        return false;
    };
    matches!(kind, "spotify:track" | "spotify:episode")
        && id.len() == 22
        && id.bytes().all(|c| c.is_ascii_alphanumeric())
}

fn is_connect_context(uri: &str) -> bool {
    if uri.is_empty()
        || uri.starts_with("mystify:")
        || uri.starts_with("spotify:mystify:")
        || uri.starts_with("spotify:search:")
        || uri.starts_with("spotify:local:")
        || uri == "spotify:collection"
    {
        return false;
    }
    if uri.starts_with("spotify:station:") || uri.starts_with("spotify:list:jam-list:") {
        return true;
    }
    if let Some(rest) = uri.strip_prefix("spotify:user:") {
        return rest.strip_suffix(":collection").is_some_and(|u| !u.is_empty());
    }
    let Some((kind, id)) = uri.rsplit_once(':') else {
        return false;
    };
    matches!(
        kind,
        "spotify:playlist"
            | "spotify:album"
            | "spotify:artist"
            | "spotify:show"
            | "spotify:track"
            | "spotify:episode"
    ) && id.len() == 22
        && id.bytes().all(|c| c.is_ascii_alphanumeric())
}

fn make_provided_track(track: &Track, provider: &str, idx: usize) -> ProvidedTrack {
    let mut metadata = HashMap::from([
        ("title".into(), track.title.clone()),
        ("artist_name".into(), track.artist_names.clone()),
        ("duration".into(), track.duration_ms.to_string()),
    ]);
    if let Some(album) = &track.album {
        metadata.insert("album_title".into(), album.name.clone());
    }
    if let Some(url) = track.art.pick(640) {
        if let Some(id) = url.strip_prefix("https://i.scdn.co/image/") {
            metadata.insert("image_url".into(), format!("spotify:image:{id}"));
        }
    }
    ProvidedTrack {
        uri: track.uri.clone(),
        uid: format!("{provider}:{idx}"),
        metadata,
        provider: provider.into(),
        album_uri: track.album.as_ref().map(|a| a.uri.clone()).unwrap_or_default(),
        artist_uri: track.artists.first().map(|a| a.uri.clone()).unwrap_or_default(),
        ..Default::default()
    }
}

fn build_put_state(
    id: &str,
    device_name: &str,
    snap: &PlayerState,
    message_id: u32,
    reason: PutStateReason,
    last_sender: &str,
    last_cmd_id: u32,
    started_playing_at: u64,
) -> PutStateRequest {
    let has_spotify_track = snap
        .now_playing
        .as_ref()
        .is_some_and(|t| is_spotify_item(&t.uri));
    let is_active = has_spotify_track && (snap.playing || snap.audio_loading);
    let mut remote = RemoteState::new();
    let ts = now_ms();

    if let Some(track) = snap.now_playing.as_ref().filter(|_| has_spotify_track) {
        let ctx_uri = if is_connect_context(&snap.context_uri) {
            snap.context_uri.clone()
        } else {
            track.uri.clone()
        };
        remote.timestamp = ts as i64;
        remote.context_uri = ctx_uri.clone();
        remote.context_url = format!("context://{ctx_uri}");
        remote.index = MessageField::some(ContextIndex {
            track: snap.context_index as u32,
            ..Default::default()
        });
        remote.track = MessageField::some(make_provided_track(track, "context", snap.context_index));
        remote.playback_id = format!("ios-{}", snap.playback_generation);
        remote.playback_speed = if snap.is_playing() { 1.0 } else { 0.0 };
        remote.position_as_of_timestamp = snap.position_ms as i64;
        remote.position = snap.position_ms as i64;
        remote.duration = snap.duration_ms as i64;
        remote.is_playing = is_active;
        remote.is_paused = snap.paused || !snap.is_playing();
        remote.is_buffering = snap.audio_loading;
        remote.options = MessageField::some(ContextPlayerOptions {
            shuffling_context: snap.shuffle,
            repeating_context: snap.repeat == RepeatMode::Context,
            repeating_track: snap.repeat == RepeatMode::Track,
            ..Default::default()
        });
        remote.next_tracks = snap
            .upcoming
            .iter()
            .take(12)
            .enumerate()
            .filter(|(_, item)| is_spotify_item(&item.track.uri))
            .map(|(i, item)| {
                let prov = match item.source {
                    UpcomingSource::UserQueue(_) => "queue",
                    _ => "context",
                };
                make_provided_track(&item.track, prov, i)
            })
            .collect();
    }

    PutStateRequest {
        member_type: MemberType::CONNECT_STATE.into(),
        is_active,
        put_state_reason: reason.into(),
        client_side_timestamp: ts,
        started_playing_at: if is_active { started_playing_at } else { 0 },
        message_id,
        last_command_sent_by_device_id: last_sender.into(),
        last_command_message_id: last_cmd_id,
        device: MessageField::some(Device {
            device_info: MessageField::some(make_device_info(id, device_name, snap.volume)),
            player_state: MessageField::some(remote),
            ..Default::default()
        }),
        ..Default::default()
    }
}

fn decode_payload(value: &Value) -> Option<Vec<u8>> {
    const LIMIT: usize = 2 * 1024 * 1024;
    let encoded = value.as_str()?;
    if encoded.len() > LIMIT * 2 {
        return None;
    }
    let data = STANDARD.decode(encoded).ok()?;
    if !data.starts_with(&[0x1f, 0x8b]) {
        return (data.len() <= LIMIT).then_some(data);
    }
    let mut out = Vec::new();
    flate2::read::GzDecoder::new(&data[..])
        .take(LIMIT as u64 + 1)
        .read_to_end(&mut out)
        .ok()?;
    (out.len() <= LIMIT).then_some(out)
}

fn from_gid(bytes: &[u8]) -> Option<String> {
    let mut id = u128::from_be_bytes(bytes.try_into().ok()?);
    let mut digits = [0u8; 22];
    for digit in digits.iter_mut().rev() {
        *digit = b"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"[(id % 62) as usize];
        id /= 62;
    }
    Some(format!("spotify:track:{}", std::str::from_utf8(&digits).ok()?))
}

#[derive(Clone)]
struct ConnectClient {
    connection_id: String,
    local_id: String,
    session: AuthSession,
    http: reqwest::Client,
}

impl ConnectClient {
    async fn put_state(&self, req: &PutStateRequest) -> ConnResult<Cluster> {
        let body = req.write_to_bytes().map_err(|_| "Invalid connect state".to_string())?;
        let data = self
            .proto_request(reqwest::Method::PUT, &format!("devices/{}", self.local_id), body)
            .await?;
        Cluster::parse_from_bytes(&data).map_err(|_| "Invalid cluster protobuf".to_string())
    }

    async fn get_cluster(&self) -> ConnResult<Cluster> {
        let data = self
            .proto_request(
                reqwest::Method::GET,
                &format!("cluster?device_id={}", self.local_id),
                vec![],
            )
            .await?;
        Cluster::parse_from_bytes(&data).map_err(|_| "Invalid cluster protobuf".to_string())
    }

    async fn delete_device(&self) {
        let _ = self
            .proto_request(reqwest::Method::DELETE, &format!("devices/{}", self.local_id), vec![])
            .await;
    }

    async fn proto_request(&self, method: reqwest::Method, path: &str, body: Vec<u8>) -> ConnResult<Vec<u8>> {
        let token = self.session.token().await.map_err(|_| "Sign in again".to_string())?;
        let resp = self
            .http
            .request(method, format!("{CONNECT_BASE}/{path}"))
            .bearer_auth(&token)
            .header("X-Spotify-Connection-Id", &self.connection_id)
            .header("Content-Type", "application/x-protobuf")
            .header("Accept", "application/x-protobuf")
            .header(reqwest::header::CONTENT_LENGTH, body.len())
            .body(body)
            .send()
            .await
            .map_err(|e| format!("Connect transport error: {e}"))?;
        let status = resp.status().as_u16();
        match status {
            200..=299 => resp.bytes().await.map(|b| b.to_vec()).map_err(|_| "Incomplete response".into()),
            401 => {
                let _ = self.session.refresh_after_unauthorized(&token).await;
                Err("Session refreshed; retry".into())
            }
            429 => Err("Rate limited".into()),
            _ => Err(format!("Connect HTTP {status}")),
        }
    }

    async fn json_request(&self, method: reqwest::Method, path: &str, body: &Value) -> ConnResult<Vec<u8>> {
        let token = self.session.token().await.map_err(|_| "Sign in again".to_string())?;
        let resp = self
            .http
            .request(method, format!("{CONNECT_BASE}/{path}"))
            .bearer_auth(&token)
            .header("X-Spotify-Connection-Id", &self.connection_id)
            .header("Content-Type", "application/json")
            .header("Accept", "application/json")
            .json(body)
            .send()
            .await
            .map_err(|e| format!("Connect command failed: {e}"))?;
        let status = resp.status().as_u16();
        match status {
            200..=299 => resp.bytes().await.map(|b| b.to_vec()).map_err(|_| "Incomplete response".into()),
            401 => {
                let _ = self.session.refresh_after_unauthorized(&token).await;
                Err("Refreshing session".into())
            }
            429 => Err("Rate limited".into()),
            _ => Err(format!("Connect command HTTP {status}")),
        }
    }

    async fn send_command(&self, target: &str, cmd: &Value) -> ConnResult<()> {
        let body = json!({
            "command": cmd,
            "connection_type": "CONNECT",
            "intent_id": Uuid::new_v4().to_string(),
        });
        self.json_request(
            reqwest::Method::POST,
            &format!("player/command/from/{}/to/{}", self.local_id, target),
            &body,
        )
        .await
        .map(|_| ())
    }

    async fn transfer(&self, from: &str, to: &str, paused: bool) -> ConnResult<()> {
        if !from.is_empty() && from != to {
            let body = json!({
                "transfer_options": {
                    "restore_paused": if paused { "pause" } else { "resume" },
                    "restore_position": "extrapolate",
                }
            });
            if self
                .json_request(
                    reqwest::Method::POST,
                    &format!("connect/transfer/from/{from}/to/{to}"),
                    &body,
                )
                .await
                .is_ok()
            {
                return Ok(());
            }
        }
        // Fallback to Web API transfer
        let token = self.session.token().await.map_err(|_| "Sign in again".to_string())?;
        let resp = self
            .http
            .put("https://api.spotify.com/v1/me/player")
            .bearer_auth(&token)
            .header("Content-Type", "application/json")
            .json(&json!({ "device_ids": [to], "play": !paused }))
            .send()
            .await
            .map_err(|e| format!("Transfer failed: {e}"))?;
        if resp.status().is_success() {
            Ok(())
        } else {
            Err(format!("Transfer HTTP {}", resp.status().as_u16()))
        }
    }

    async fn set_volume(&self, target: &str, raw: u32) -> ConnResult<()> {
        let body = json!({
            "volume": raw.min(65535),
            "connection_type": "CONNECT",
        });
        self.json_request(
            reqwest::Method::PUT,
            &format!("connect/volume/from/{}/to/{}", self.local_id, target),
            &body,
        )
        .await
        .map(|_| ())
    }

    async fn web_devices(&self, active_id: &str) -> Vec<ConnectDeviceDto> {
        let Ok(token) = self.session.token().await else {
            return Vec::new();
        };
        let Ok(resp) = self
            .http
            .get("https://api.spotify.com/v1/me/player/devices")
            .bearer_auth(&token)
            .header("Accept", "application/json")
            .send()
            .await
        else {
            return Vec::new();
        };
        if !resp.status().is_success() {
            return Vec::new();
        }
        let Ok(body) = resp.json::<Value>().await else {
            return Vec::new();
        };
        let Some(arr) = body.get("devices").and_then(Value::as_array) else {
            return Vec::new();
        };
        arr.iter()
            .filter_map(|d| {
                let id = d.get("id").and_then(Value::as_str)?.trim();
                if id.is_empty() || d.get("is_private_session").and_then(Value::as_bool) == Some(true) {
                    return None;
                }
                let name = d
                    .get("name")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .unwrap_or("Device");
                let restricted = d.get("is_restricted").and_then(Value::as_bool).unwrap_or(false);
                let supports_volume = d.get("supports_volume").and_then(Value::as_bool).unwrap_or(true);
                let vol_pct = d.get("volume_percent").and_then(Value::as_u64).unwrap_or(0).min(100) as f32;
                let is_active = d.get("is_active").and_then(Value::as_bool).unwrap_or(false)
                    || (!active_id.is_empty() && id == active_id);
                Some(ConnectDeviceDto {
                    id: id.into(),
                    name: name.into(),
                    kind: d
                        .get("type")
                        .and_then(Value::as_str)
                        .map(web_kind_str)
                        .unwrap_or("device")
                        .into(),
                    volume: (vol_pct / 100.0).clamp(0.0, 1.0),
                    is_active,
                    is_self: id == self.local_id,
                    is_offline: false,
                    can_play: true,
                    can_be_controlled: !restricted,
                    can_transfer: !restricted,
                    disable_volume: !supports_volume,
                    brand: String::new(),
                    model: String::new(),
                })
            })
            .collect()
    }
}

async fn open_dealer(session: &AuthSession, local_id: &str) -> ConnResult<(Socket, ConnectClient)> {
    let token = session.token().await.map_err(|_| "Sign in again".to_string())?;
    let mut url = reqwest::Url::parse("https://dealer.g2.spotify.com:443/").expect("static url");
    url.query_pairs_mut().append_pair("access_token", &token);

    let ws_http = mystify_core::proxy::client_builder()
        .http1_only()
        .redirect(reqwest::redirect::Policy::none())
        .build()
        .map_err(|_| "HTTP unavailable".to_string())?;

    let key = generate_key();
    let response = ws_http
        .get(url)
        .header("Connection", "Upgrade")
        .header("Upgrade", "websocket")
        .header("Sec-WebSocket-Version", "13")
        .header("Sec-WebSocket-Key", &key)
        .header("User-Agent", mystify_core::client::SPOTIFY_USER_AGENT)
        .header("App-Platform", "Win32")
        .header("Spotify-App-Version", mystify_core::client::SPOTIFY_DESKTOP_VERSION)
        .send()
        .await
        .map_err(|_| "Dealer unavailable".to_string())?;

    let accept = response.headers().get("Sec-WebSocket-Accept");
    if response.status() != reqwest::StatusCode::SWITCHING_PROTOCOLS
        || accept.is_none_or(|a| a.as_bytes() != derive_accept_key(key.as_bytes()).as_bytes())
    {
        return Err("Dealer handshake rejected".into());
    }
    let upgraded = response.upgrade().await.map_err(|_| "WebSocket upgrade failed".to_string())?;
    let mut socket = WebSocketStream::from_raw_socket(upgraded, Role::Client, None).await;

    let hello = recv_frame(&mut socket).await?;
    let connection_id = hello["headers"]["Spotify-Connection-Id"]
        .as_str()
        .filter(|s| !s.is_empty())
        .ok_or_else(|| "Missing Spotify-Connection-Id".to_string())?
        .to_string();

    let mut headers = reqwest::header::HeaderMap::new();
    headers.insert("app-platform", HeaderValue::from_static("Win32"));
    let http = mystify_core::proxy::client_builder()
        .timeout(Duration::from_secs(10))
        .pool_idle_timeout(Duration::from_secs(20))
        .redirect(reqwest::redirect::Policy::none())
        .default_headers(headers)
        .user_agent(mystify_core::client::SPOTIFY_USER_AGENT)
        .build()
        .map_err(|_| "Connect HTTP client error".to_string())?;

    Ok((
        socket,
        ConnectClient {
            connection_id,
            local_id: local_id.into(),
            session: session.clone(),
            http,
        },
    ))
}

async fn recv_frame(socket: &mut Socket) -> ConnResult<Value> {
    loop {
        match socket.next().await {
            Some(Ok(Frame::Text(text))) => {
                if let Ok(v) = serde_json::from_str(&text) {
                    return Ok(v);
                }
            }
            Some(Ok(Frame::Ping(_))) => {
                socket.flush().await.map_err(|_| "Disconnected".to_string())?;
            }
            Some(Ok(Frame::Pong(_))) => return Ok(json!({ "type": "pong" })),
            Some(Ok(Frame::Close(_))) => return Err("Dealer closed connection".into()),
            Some(Ok(_)) => continue,
            _ => return Err("Dealer disconnected".into()),
        }
    }
}

fn publish_cluster(
    view: &watch::Sender<ConnectSnapshotDto>,
    cluster: &Cluster,
    local_id: &str,
    web_extra: &[ConnectDeviceDto],
    wake: &Arc<dyn Fn() + Send + Sync>,
) {
    let active_id = cluster.active_device_id.clone();
    let mut devices: Vec<ConnectDeviceDto> = cluster
        .device
        .iter()
        .map(|(id, d)| {
            let caps = &d.capabilities;
            let offline = d.is_offline;
            ConnectDeviceDto {
                id: id.clone(),
                name: if d.name.is_empty() { "Device".into() } else { d.name.clone() },
                kind: device_kind_str(d.device_type.enum_value_or_default() as i32).into(),
                volume: (d.volume.min(65535) as f32 / 65535.0).clamp(0.0, 1.0),
                is_active: id == &active_id,
                is_self: id == local_id,
                is_offline: offline,
                can_play: d.can_play,
                can_be_controlled: caps.is_controllable && !offline && !caps.connect_disabled,
                can_transfer: d.can_play
                    && !offline
                    && d.disallow_transfer_reasons.is_empty()
                    && !caps.connect_disabled,
                disable_volume: caps.disable_volume,
                brand: d.brand.clone(),
                model: d.model.clone(),
            }
        })
        .collect();

    for extra in web_extra {
        if extra.id == local_id || devices.iter().any(|d| d.id == extra.id) {
            continue;
        }
        devices.push(extra.clone());
    }

    devices.sort_by(|a, b| {
        b.is_active
            .cmp(&a.is_active)
            .then_with(|| b.is_self.cmp(&a.is_self))
            .then_with(|| a.is_offline.cmp(&b.is_offline))
            .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase()))
    });

    let active_is_remote = !active_id.is_empty() && active_id != local_id;
    let active_device_name = devices
        .iter()
        .find(|d| d.id == active_id)
        .map(|d| d.name.clone())
        .unwrap_or_default();

    let remote_playback = if active_is_remote {
        let p = &cluster.player_state;
        let t = &p.track;
        if !t.uri.is_empty() {
            let meta = &t.metadata;
            let repeat = if p.options.repeating_track {
                "track"
            } else if p.options.repeating_context {
                "context"
            } else {
                "off"
            };
            let raw_img = meta
                .get("image_xlarge_url")
                .or_else(|| meta.get("image_large_url"))
                .or_else(|| meta.get("image_url"))
                .map(String::as_str)
                .unwrap_or_default();
            Some(RemotePlaybackDto {
                active_device_id: active_id.clone(),
                active_device_name,
                context_uri: p.context_uri.clone(),
                track_uri: t.uri.clone(),
                title: meta.get("title").cloned().unwrap_or_default(),
                artist: meta.get("artist_name").cloned().unwrap_or_default(),
                album: meta.get("album_title").cloned().unwrap_or_default(),
                image_url: resolve_spotify_image(raw_img),
                position_ms: p.position_as_of_timestamp.max(0) as u64,
                duration_ms: p.duration.max(0) as u64,
                is_playing: p.is_playing && !p.is_paused,
                is_paused: p.is_paused,
                shuffle: p.options.shuffling_context,
                repeat: repeat.into(),
                timestamp_ms: p.timestamp.max(0) as u64,
            })
        } else {
            None
        }
    } else {
        None
    };

    view.send_modify(|s| {
        s.connected = true;
        s.active_device_id = active_id;
        s.active_is_remote = active_is_remote;
        s.devices = devices;
        s.remote_playback = remote_playback;
        s.status = if active_is_remote {
            "Controlling remote device".into()
        } else {
            "Connected · Ready".into()
        };
        s.error = None;
        s.revision = s.revision.saturating_add(1);
    });
    wake();
}

async fn apply_inbound_command(
    cmd: &Value,
    api: &ApiClient,
    pf: &Pathfinder,
    sp: &SpClient,
    player: &Player,
) -> bool {
    let endpoint = cmd["endpoint"].as_str().unwrap_or_default();
    match endpoint {
        "pause" => {
            player.send(PlayerCommand::SetPaused(true));
            true
        }
        "resume" => {
            player.send(PlayerCommand::SetPaused(false));
            true
        }
        "skip_next" => {
            player.next();
            true
        }
        "skip_prev" => {
            player.previous();
            true
        }
        "seek_to" => {
            if let Some(ms) = cmd["value"].as_u64().or_else(|| cmd["position"].as_u64()) {
                player.seek_ms(ms);
                return true;
            }
            false
        }
        "set_shuffling_context" => {
            if let Some(on) = cmd["value"].as_bool() {
                player.set_shuffle(on);
                return true;
            }
            false
        }
        "set_repeating_track" => {
            if let Some(on) = cmd["value"].as_bool() {
                player.set_repeat(if on { RepeatMode::Track } else { RepeatMode::Off });
                return true;
            }
            false
        }
        "set_repeating_context" => {
            if let Some(on) = cmd["value"].as_bool() {
                player.set_repeat(if on { RepeatMode::Context } else { RepeatMode::Off });
                return true;
            }
            false
        }
        "add_to_queue" | "play_as_next_in_queue" => {
            if let Some(uri) = cmd["track"]["uri"].as_str().filter(|u| is_spotify_item(u)) {
                if let Ok(track) = catalog::load_track(pf, uri).await {
                    if endpoint == "play_as_next_in_queue" {
                        player.play_next(track);
                    } else {
                        player.add_to_queue(track);
                    }
                    return true;
                }
            }
            false
        }
        "transfer" => {
            let Some(bytes) = decode_payload(&cmd["data"]) else {
                return false;
            };
            let Ok(data) = TransferState::parse_from_bytes(&bytes) else {
                return false;
            };
            let Some(p) = data.playback.as_ref() else {
                return false;
            };
            let mut uri = p.current_track.uri.clone();
            if uri.is_empty() {
                if let Some(resolved) = from_gid(&p.current_track.gid) {
                    uri = resolved;
                }
            }
            if !is_spotify_item(&uri) {
                return false;
            }
            let paused = match cmd["options"]["restore_paused"]
                .as_str()
                .unwrap_or_default()
                .to_ascii_lowercase()
                .as_str()
            {
                "pause" => true,
                "resume" => false,
                _ => p.is_paused,
            };
            let elapsed = now_ms().saturating_sub(p.timestamp.max(0) as u64);
            let mut pos_ms = p.position_as_of_timestamp.max(0) as u64;
            if !p.is_paused && elapsed < 300_000 {
                pos_ms = pos_ms.saturating_add(elapsed);
            }
            let ctx_uri = data
                .current_session
                .as_ref()
                .and_then(|s| s.context.as_ref())
                .map(|c| c.uri.clone())
                .unwrap_or_default();
            let (label, tracks, idx) = resolve_context_and_track(api, pf, sp, &ctx_uri, &uri).await;
            if tracks.is_empty() {
                return false;
            }
            let opts = &data.options;
            player.set_shuffle(opts.shuffling_context);
            player.set_repeat(if opts.repeating_track {
                RepeatMode::Track
            } else if opts.repeating_context {
                RepeatMode::Context
            } else {
                RepeatMode::Off
            });
            player.send(PlayerCommand::Transfer {
                label,
                uri: if ctx_uri.is_empty() { uri } else { ctx_uri },
                tracks,
                index: idx,
                position_ms: pos_ms,
                paused,
            });
            true
        }
        "play" => {
            let ctx_uri = cmd["context"]["uri"].as_str().unwrap_or_default().to_string();
            let track_uri = cmd["options"]["skip_to"]["track_uri"]
                .as_str()
                .or_else(|| cmd["options"]["skip_to"]["uri"].as_str())
                .or_else(|| cmd["track"]["uri"].as_str())
                .unwrap_or_default()
                .to_string();
            let pos_ms = cmd["options"]["seek_to"].as_u64().unwrap_or(0);
            let paused = cmd["options"]["initially_paused"].as_bool().unwrap_or(false);
            let (label, tracks, idx) = resolve_context_and_track(api, pf, sp, &ctx_uri, &track_uri).await;
            if tracks.is_empty() {
                return false;
            }
            player.send(PlayerCommand::Transfer {
                label,
                uri: if ctx_uri.is_empty() { track_uri } else { ctx_uri },
                tracks,
                index: idx,
                position_ms: pos_ms,
                paused,
            });
            true
        }
        _ => false,
    }
}

async fn resolve_context_and_track(
    api: &ApiClient,
    pf: &Pathfinder,
    sp: &SpClient,
    ctx_uri: &str,
    track_uri: &str,
) -> (String, Vec<Track>, usize) {
    if ctx_uri.starts_with("spotify:album:") {
        if let Ok(album) = catalog::load_album(pf, ctx_uri).await {
            if !album.tracks.is_empty() {
                let idx = album
                    .tracks
                    .iter()
                    .position(|t| t.uri == track_uri)
                    .unwrap_or(0);
                return (album.title, album.tracks, idx);
            }
        }
    } else if ctx_uri.starts_with("spotify:playlist:") {
        if let Ok(pl) = catalog::load_playlist_for(sp, api, ctx_uri, None).await {
            if !pl.tracks.is_empty() {
                let idx = pl
                    .tracks
                    .iter()
                    .position(|t| t.uri == track_uri)
                    .unwrap_or(0);
                return (pl.title, pl.tracks, idx);
            }
        }
    } else if ctx_uri.starts_with("spotify:artist:") {
        if let Ok(artist) = catalog::load_artist(pf, ctx_uri).await {
            if !artist.top_tracks.is_empty() {
                let idx = artist
                    .top_tracks
                    .iter()
                    .position(|t| t.uri == track_uri)
                    .unwrap_or(0);
                return (artist.name, artist.top_tracks, idx);
            }
        }
    }
    if is_spotify_item(track_uri) {
        if let Ok(track) = catalog::load_track(pf, track_uri).await {
            let label = track.title.clone();
            return (label, vec![track], 0);
        }
    }
    (String::new(), Vec::new(), 0)
}

fn apply_jam_update(jam_state: &Arc<Mutex<JamStateDto>>, update: JamUpdate, username: Option<&str>) {
    let mut guard = jam_state.lock().unwrap_or_else(|e| e.into_inner());
    let reason = format!("{:?}", update.reason);
    if update.reason.is_session_ended() {
        *guard = JamStateDto {
            active: false,
            session: None,
            invite_url: None,
            is_host: false,
            member_count: 0,
            last_reason: Some(reason),
        };
    } else if let Some(session) = update.session {
        let is_host = session.is_session_owner
            || session
                .host_member()
                .zip(username)
                .is_some_and(|(h, me)| h.username.eq_ignore_ascii_case(me) || h.id.eq_ignore_ascii_case(me));
        let count = session.session_members.len();
        let invite = guard.invite_url.clone().or_else(|| session.share_url());
        *guard = JamStateDto {
            active: true,
            session: Some(session),
            invite_url: invite,
            is_host,
            member_count: count,
            last_reason: Some(reason),
        };
    }
}

#[allow(clippy::too_many_arguments)]
async fn run_loop(
    auth: AuthSession,
    api: ApiClient,
    pf: Pathfinder,
    sp: SpClient,
    player: Player,
    local_id: String,
    device_name: String,
    view: watch::Sender<ConnectSnapshotDto>,
    mut cmd_rx: mpsc::UnboundedReceiver<ControlRequest>,
    jam_state: Arc<Mutex<JamStateDto>>,
    wake: Arc<dyn Fn() + Send + Sync>,
) {
    let mut backoff_secs = 2u64;
    loop {
        match open_dealer(&auth, &local_id).await {
            Ok((mut socket, client)) => {
                backoff_secs = 2;
                let conn_id = client.connection_id.clone();
                view.send_modify(|s| {
                    s.connection_id = conn_id.clone();
                    s.status = "Registering iPhone...".into();
                });

                let snap0 = player.snapshot();
                let mut msg_id = 1u32;
                let mut started_at = now_ms();
                let init_req = build_put_state(
                    &local_id,
                    &device_name,
                    &snap0,
                    msg_id,
                    PutStateReason::NEW_CONNECTION,
                    "",
                    0,
                    started_at,
                );
                let mut web_devices = client.web_devices("").await;
                if let Ok(cluster) = client.put_state(&init_req).await {
                    publish_cluster(&view, &cluster, &local_id, &web_devices, &wake);
                }

                // Refresh active Jam state right after Dealer connects
                let jam_client = jam::JamClient::new(api.clone());
                if let Ok(Some(session)) = jam_client
                    .current_session(Some(&local_id), Some(&conn_id))
                    .await
                {
                    let invite = jam_client.generate_invite_link(&session).await;
                    let me = auth.username();
                    let is_host = session.is_session_owner
                        || session
                            .host_member()
                            .zip(me.as_deref())
                            .is_some_and(|(h, u)| h.username.eq_ignore_ascii_case(u));
                    let count = session.session_members.len();
                    if let Ok(mut g) = jam_state.lock() {
                        *g = JamStateDto {
                            active: true,
                            session: Some(session),
                            invite_url: invite,
                            is_host,
                            member_count: count,
                            last_reason: None,
                        };
                    }
                    wake();
                }

                let mut last_sig: Option<(String, bool, bool, bool, u8, u32, u64)> = None;
                let mut last_refresh = Instant::now();
                let mut ping_sent: Option<Instant> = None;
                let mut tick = tokio::time::interval(Duration::from_millis(500));
                tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
                let mut heartbeat = tokio::time::interval(Duration::from_secs(15));
                heartbeat.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);

                let should_exit = loop {
                    tokio::select! {
                        _ = heartbeat.tick() => {
                            if ping_sent.is_some() {
                                break false;
                            }
                            if timeout(Duration::from_secs(5), socket.send(Frame::text("{\"type\":\"ping\"}"))).await.is_err() {
                                break false;
                            }
                            ping_sent = Some(Instant::now());
                        }
                        req = cmd_rx.recv() => {
                            match req {
                                None | Some(ControlRequest::Shutdown) => {
                                    client.delete_device().await;
                                    let _ = socket.close(None).await;
                                    break true;
                                }
                                Some(ControlRequest::Refresh) => {
                                    let active_now = view.borrow().active_device_id.clone();
                                    web_devices = client.web_devices(&active_now).await;
                                    if let Ok(cluster) = client.get_cluster().await {
                                        publish_cluster(&view, &cluster, &local_id, &web_devices, &wake);
                                    }
                                }
                                Some(ControlRequest::Transfer { from, to, paused }) => {
                                    let res = client.transfer(&from, &to, paused).await;
                                    if let Err(err) = res {
                                        view.send_modify(|s| { s.error = Some(err); s.revision += 1; });
                                        wake();
                                    } else {
                                        tokio::time::sleep(Duration::from_millis(350)).await;
                                        if let Ok(cluster) = client.get_cluster().await {
                                            publish_cluster(&view, &cluster, &local_id, &web_devices, &wake);
                                        }
                                    }
                                }
                                Some(ControlRequest::Command { target, command }) => {
                                    if let Err(err) = client.send_command(&target, &command).await {
                                        view.send_modify(|s| { s.error = Some(err); s.revision += 1; });
                                        wake();
                                    }
                                }
                                Some(ControlRequest::Volume { target, raw }) => {
                                    if let Err(err) = client.set_volume(&target, raw).await {
                                        view.send_modify(|s| { s.error = Some(err); s.revision += 1; });
                                        wake();
                                    }
                                }
                            }
                        }
                        _ = tick.tick() => {
                            if ping_sent.is_some_and(|p| p.elapsed() > Duration::from_secs(12)) {
                                break false;
                            }
                            let snap = player.snapshot();
                            let uri = snap.now_playing.as_ref().map(|t| t.uri.clone()).unwrap_or_default();
                            let rep = match snap.repeat {
                                RepeatMode::Off => 0,
                                RepeatMode::Context => 1,
                                RepeatMode::Track => 2,
                            };
                            let vol_step = (snap.volume * 100.0).round() as u32;
                            let sig = (uri, snap.is_playing(), snap.paused, snap.shuffle, rep, vol_step, snap.playback_generation);
                            if last_sig.as_ref() != Some(&sig) {
                                if snap.is_playing() && last_sig.as_ref().is_none_or(|p| !p.1) {
                                    started_at = now_ms();
                                }
                                last_sig = Some(sig);
                                msg_id = msg_id.wrapping_add(1);
                                let req = build_put_state(
                                    &local_id,
                                    &device_name,
                                    &snap,
                                    msg_id,
                                    PutStateReason::PLAYER_STATE_CHANGED,
                                    "",
                                    0,
                                    started_at,
                                );
                                if let Ok(cluster) = client.put_state(&req).await {
                                    if !cluster.active_device_id.is_empty() && cluster.active_device_id != local_id && snap.is_playing() {
                                        player.send(PlayerCommand::SetPaused(true));
                                    }
                                    publish_cluster(&view, &cluster, &local_id, &web_devices, &wake);
                                }
                            } else if last_refresh.elapsed() >= Duration::from_secs(20) {
                                last_refresh = Instant::now();
                                let active_now = view.borrow().active_device_id.clone();
                                web_devices = client.web_devices(&active_now).await;
                                if let Ok(cluster) = client.get_cluster().await {
                                    publish_cluster(&view, &cluster, &local_id, &web_devices, &wake);
                                }
                            }
                        }
                        frame = recv_frame(&mut socket) => {
                            let Ok(v) = frame else {
                                break false;
                            };
                            match v["type"].as_str() {
                                Some("pong") => ping_sent = None,
                                Some("ping") => {
                                    let _ = socket.send(Frame::text("{\"type\":\"pong\"}")).await;
                                }
                                Some("message") => {
                                    let Some(raw_uri) = v["uri"].as_str() else { continue };
                                    if jam::is_jam_dealer_uri(raw_uri) {
                                        let raw_payload = &v["payloads"][0];
                                        let bytes = if raw_payload.is_object() || raw_payload.is_array() {
                                            serde_json::to_vec(raw_payload).ok()
                                        } else if let Some(s) = raw_payload.as_str() {
                                            if s.trim_start().starts_with('{') {
                                                Some(s.as_bytes().to_vec())
                                            } else {
                                                decode_payload(raw_payload)
                                            }
                                        } else {
                                            None
                                        };
                                        if let Some(bytes) = bytes {
                                            if let Some(update) = jam::parse_dealer_session_update(raw_uri, &bytes) {
                                                apply_jam_update(&jam_state, update, auth.username().as_deref());
                                                wake();
                                            }
                                        }
                                        continue;
                                    }
                                    let Some(uri) = raw_uri.strip_prefix("hm://connect-state/v1/") else { continue };
                                    let Some(bytes) = decode_payload(&v["payloads"][0]) else { continue };
                                    if uri == "cluster" {
                                        if let Ok(update) = ClusterUpdate::parse_from_bytes(&bytes) {
                                            if !update.cluster.active_device_id.is_empty()
                                                && update.cluster.active_device_id != local_id
                                                && player.snapshot().is_playing()
                                            {
                                                player.send(PlayerCommand::SetPaused(true));
                                            }
                                            publish_cluster(&view, &update.cluster, &local_id, &web_devices, &wake);
                                        }
                                    } else if uri == "connect/volume" {
                                        if let Ok(cmd) = SetVolumeCommand::parse_from_bytes(&bytes) {
                                            player.set_volume(cmd.volume.clamp(0, 65535) as f32 / 65535.0);
                                        }
                                    }
                                }
                                Some("request") => {
                                    let Some(key) = v["key"].as_str().filter(|s| !s.is_empty()) else { continue };
                                    let mut success = v["message_ident"] == "hm://connect-state/v1/ping";
                                    if !success && v["message_ident"] == "hm://connect-state/v1/player/command" {
                                        let payload_obj = if let Some(comp) = v["payload"].get("compressed") {
                                            decode_payload(comp).and_then(|b| serde_json::from_slice::<Value>(&b).ok())
                                        } else {
                                            Some(v["payload"].clone())
                                        };
                                        if let Some(body) = payload_obj {
                                            let cmd = &body["command"];
                                            if timeout(Duration::from_secs(8), apply_inbound_command(cmd, &api, &pf, &sp, &player))
                                                .await
                                                .unwrap_or(false)
                                            {
                                                success = true;
                                                let sender = body["sent_by_device_id"].as_str().unwrap_or_default();
                                                let cmd_id = body["message_id"].as_u64().unwrap_or_default() as u32;
                                                msg_id = msg_id.wrapping_add(1);
                                                let ack_req = build_put_state(
                                                    &local_id,
                                                    &device_name,
                                                    &player.snapshot(),
                                                    msg_id,
                                                    PutStateReason::PLAYER_STATE_CHANGED,
                                                    sender,
                                                    cmd_id,
                                                    started_at,
                                                );
                                                if let Ok(cluster) = client.put_state(&ack_req).await {
                                                    publish_cluster(&view, &cluster, &local_id, &web_devices, &wake);
                                                }
                                            }
                                        }
                                    }
                                    let reply = json!({
                                        "type": "reply",
                                        "key": key,
                                        "payload": { "success": success }
                                    });
                                    let _ = socket.send(Frame::text(reply.to_string())).await;
                                }
                                _ => {}
                            }
                        }
                    }
                };

                if should_exit {
                    return;
                }
            }
            Err(err) => {
                view.send_modify(|s| {
                    s.connected = false;
                    s.status = format!("Reconnecting ({err})...");
                    s.error = Some(err);
                    s.revision += 1;
                });
                wake();
            }
        }

        // Wait before reconnecting, still honoring Shutdown immediately
        tokio::select! {
            _ = tokio::time::sleep(Duration::from_secs(backoff_secs)) => {}
            req = cmd_rx.recv() => {
                if matches!(req, None | Some(ControlRequest::Shutdown)) {
                    return;
                }
            }
        }
        backoff_secs = (backoff_secs * 2).min(30);
    }
}
