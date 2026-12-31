//! C-ABI bridge exposing Mystify's Rust Spotify core, audio decoder, and playback
//! engine to the native SwiftUI iOS client (`libmystify_ios.a`).
//!
//! Every exported function returns a heap-allocated UTF-8 JSON C string of the
//! form `{"ok":true,"data":...}` or `{"ok":false,"error":"..."}` that the caller
//! must release with [`mystify_ios_free_string`]. All entry points are wrapped in
//! `catch_unwind` so Rust panics can never unwind across the C FFI boundary.

use mystify_core::catalog::{self, Track};
use mystify_core::login::{self, DeviceCode, DevicePoll, DEFAULT_SCOPES};
use mystify_core::spclient::{self, AudioQuality};
use mystify_core::{actions, lyrics, proxy, time_zone, user_data, ApiClient, AudioCache, AuthSession, Pathfinder, SpClient};
use mystify_player::{Player, PlayerCommand, PlayerState, RepeatMode, UpcomingSource, EQ_BANDS, EQ_MAX_DB};
use serde::{Deserialize, Serialize};
use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::PathBuf;
use std::sync::{Arc, Mutex, OnceLock};

const AUDIO_CACHE_BYTES: u64 = 512 * 1024 * 1024;
const MAX_CROSSFADE_MS: u64 = 12_000;

static RUNTIME: OnceLock<IosRuntime> = OnceLock::new();
static IOS_TIMEZONE: Mutex<Option<String>> = Mutex::new(None);
static WAKER_CB: Mutex<Option<extern "C" fn()>> = Mutex::new(None);

struct ActiveSession {
    auth: AuthSession,
    api: ApiClient,
    pf: Pathfinder,
    sp: SpClient,
    player: Player,
}

struct IosRuntime {
    rt: tokio::runtime::Runtime,
    cache_dir: Mutex<PathBuf>,
    session: Mutex<Option<ActiveSession>>,
}

impl IosRuntime {
    fn create(cache_dir: PathBuf) -> Result<Self, String> {
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("mystify-ios-rt")
            .enable_all()
            .build()
            .map_err(|e| format!("failed to build tokio runtime: {e}"))?;
        Ok(Self {
            rt,
            cache_dir: Mutex::new(cache_dir),
            session: Mutex::new(None),
        })
    }

    fn install_session(&self, auth: AuthSession) -> AuthStatusDto {
        let cache_dir = self
            .cache_dir
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        let cache = AudioCache::new(cache_dir.join("audio"), AUDIO_CACHE_BYTES);
        let api = ApiClient::from_session(&auth);
        let pf = Pathfinder::new(api.clone());
        let sp = SpClient::new(api.clone());
        let player = Player::spawn_with(auth.clone(), cache);
        player.set_waker(|| {
            if let Ok(guard) = WAKER_CB.lock() {
                if let Some(cb) = *guard {
                    cb();
                }
            }
        });
        let username = auth.username();
        let mut slot = self.session.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(prev) = slot.take() {
            prev.player.stop();
        }
        *slot = Some(ActiveSession {
            auth,
            api,
            pf,
            sp,
            player,
        });
        AuthStatusDto {
            authenticated: true,
            username,
        }
    }

    fn clear_session(&self) {
        let mut slot = self.session.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(prev) = slot.take() {
            prev.player.stop();
        }
    }

    fn with_session<T>(&self, f: impl FnOnce(&ActiveSession) -> Result<T, String>) -> Result<T, String> {
        let slot = self.session.lock().unwrap_or_else(|e| e.into_inner());
        let active = slot
            .as_ref()
            .ok_or_else(|| "not authenticated: sign in to Spotify first".to_string())?;
        f(active)
    }

    fn clone_clients(&self) -> Result<(ApiClient, Pathfinder, SpClient, Option<String>), String> {
        self.with_session(|s| Ok((s.api.clone(), s.pf.clone(), s.sp.clone(), s.auth.username())))
    }

    fn clone_player(&self) -> Result<Player, String> {
        self.with_session(|s| Ok(s.player.clone()))
    }
}

fn runtime() -> Result<&'static IosRuntime, String> {
    RUNTIME
        .get()
        .ok_or_else(|| "mystify_ios_init must be called before other FFI calls".to_string())
}

fn ios_timezone_lookup() -> Option<String> {
    IOS_TIMEZONE
        .lock()
        .ok()
        .and_then(|g| g.clone())
        .filter(|s| !s.is_empty())
}

#[derive(Serialize)]
struct OkEnvelope<T: Serialize> {
    ok: bool,
    data: T,
}

#[derive(Serialize)]
struct ErrEnvelope {
    ok: bool,
    error: String,
}

#[derive(Serialize, Deserialize, Debug, PartialEq, Eq)]
pub struct AuthStatusDto {
    pub authenticated: bool,
    pub username: Option<String>,
}

#[derive(Serialize, Deserialize, Debug)]
pub struct DeviceCodeDto {
    pub device_code: String,
    pub user_code: String,
    pub verification_uri: String,
    pub verification_uri_complete: String,
    pub expires_in: u64,
    pub interval: u64,
}

impl From<DeviceCode> for DeviceCodeDto {
    fn from(c: DeviceCode) -> Self {
        Self {
            device_code: c.device_code,
            user_code: c.user_code,
            verification_uri: c.verification_uri,
            verification_uri_complete: c.verification_uri_complete,
            expires_in: c.expires_in,
            interval: c.interval,
        }
    }
}

#[derive(Serialize, Deserialize, Debug)]
pub struct DevicePollDto {
    pub status: String,
    pub username: Option<String>,
}

#[derive(Serialize, Deserialize, Debug)]
pub struct UpcomingItemDto {
    pub source: String,
    pub source_index: usize,
    pub track: Track,
}

#[derive(Serialize, Deserialize, Debug)]
pub struct PlayerSnapshotDto {
    pub now_playing: Option<Track>,
    pub context_uri: String,
    pub context_label: String,
    pub context_len: usize,
    pub context_index: usize,
    pub shuffle: bool,
    pub repeat: String,
    pub auto_advance: bool,
    pub audio_loading: bool,
    pub playing: bool,
    pub paused: bool,
    pub position_ms: u64,
    pub duration_ms: u64,
    pub playback_generation: u64,
    pub volume: f32,
    pub format_label: String,
    pub sample_rate: u32,
    pub error: Option<String>,
    pub error_serial: u64,
    pub queued_count: usize,
    pub upcoming: Vec<UpcomingItemDto>,
}

impl PlayerSnapshotDto {
    pub fn from_state(state: &PlayerState) -> Self {
        let repeat = match state.repeat {
            RepeatMode::Off => "off",
            RepeatMode::Context => "context",
            RepeatMode::Track => "track",
        }
        .to_string();
        let upcoming = state
            .upcoming
            .iter()
            .take(50)
            .map(|item| {
                let (source, source_index) = match item.source {
                    UpcomingSource::UserQueue(i) => ("queue", i),
                    UpcomingSource::Context(i) => ("context", i),
                    UpcomingSource::SmartShuffle(i) => ("smart_shuffle", i),
                    UpcomingSource::Autoplay(i) => ("autoplay", i),
                };
                UpcomingItemDto {
                    source: source.to_string(),
                    source_index,
                    track: item.track.clone(),
                }
            })
            .collect();
        Self {
            now_playing: state.now_playing.clone(),
            context_uri: state.context_uri.clone(),
            context_label: state.context_label.clone(),
            context_len: state.context_len,
            context_index: state.context_index,
            shuffle: state.shuffle,
            repeat,
            auto_advance: state.auto_advance,
            audio_loading: state.audio_loading,
            playing: state.playing,
            paused: state.paused,
            position_ms: state.position_ms,
            duration_ms: state.duration_ms,
            playback_generation: state.playback_generation,
            volume: state.volume,
            format_label: state.format_label.clone(),
            sample_rate: state.sample_rate,
            error: state.error.clone(),
            error_serial: state.error_serial,
            queued_count: state.queued_count,
            upcoming,
        }
    }
}

#[derive(Serialize, Deserialize, Debug)]
struct LikedEntryDto {
    uri: String,
    liked: bool,
}

fn to_cstr(text: String) -> *mut c_char {
    let clean = if text.as_bytes().contains(&0) {
        text.replace('\0', "")
    } else {
        text
    };
    CString::new(clean)
        .unwrap_or_else(|_| CString::new("{\"ok\":false,\"error\":\"utf8 encoding error\"}").expect("static json"))
        .into_raw()
}

fn ok_json<T: Serialize>(data: T) -> *mut c_char {
    match serde_json::to_string(&OkEnvelope { ok: true, data }) {
        Ok(s) => to_cstr(s),
        Err(e) => err_json(format!("serialization error: {e}")),
    }
}

fn err_json(msg: impl Into<String>) -> *mut c_char {
    let payload = serde_json::to_string(&ErrEnvelope {
        ok: false,
        error: msg.into(),
    })
    .unwrap_or_else(|_| "{\"ok\":false,\"error\":\"failed to serialize error\"}".to_string());
    to_cstr(payload)
}

fn ffi_result<T: Serialize>(f: impl FnOnce() -> Result<T, String>) -> *mut c_char {
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(data)) => ok_json(data),
        Ok(Err(err)) => err_json(err),
        Err(_) => err_json("internal Rust panic in mystify-ios FFI"),
    }
}

fn read_cstr(ptr: *const c_char, name: &str) -> Result<String, String> {
    if ptr.is_null() {
        return Err(format!("null pointer passed for {name}"));
    }
    let s = unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .map_err(|_| format!("invalid UTF-8 passed for {name}"))?;
    Ok(s.to_owned())
}

fn read_optional_cstr(ptr: *const c_char) -> Result<Option<String>, String> {
    if ptr.is_null() {
        return Ok(None);
    }
    let s = unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .map_err(|_| "invalid UTF-8 string".to_string())?;
    if s.is_empty() {
        Ok(None)
    } else {
        Ok(Some(s.to_owned()))
    }
}

pub fn parse_audio_quality(raw: &str) -> Result<AudioQuality, String> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "auto" => Ok(AudioQuality::Auto),
        "lossless" | "flac" => Ok(AudioQuality::Lossless),
        "very_high" | "veryhigh" | "320" => Ok(AudioQuality::VeryHigh),
        "high" | "160" => Ok(AudioQuality::High),
        "normal" | "96" => Ok(AudioQuality::Normal),
        "low" => Ok(AudioQuality::Low),
        other => Err(format!("unsupported audio quality: {other}")),
    }
}

pub fn quality_label(q: AudioQuality) -> &'static str {
    match q {
        AudioQuality::Auto => "auto",
        AudioQuality::Lossless => "lossless",
        AudioQuality::VeryHigh => "very_high",
        AudioQuality::High => "high",
        AudioQuality::Normal => "normal",
        AudioQuality::Low => "low",
    }
}

pub fn parse_eq_gains(json: &str) -> Result<[f32; EQ_BANDS], String> {
    let vals: Vec<f32> = serde_json::from_str(json).map_err(|e| format!("invalid EQ gains JSON: {e}"))?;
    if vals.len() != EQ_BANDS {
        return Err(format!("expected {EQ_BANDS} EQ bands, got {}", vals.len()));
    }
    let mut out = [0.0f32; EQ_BANDS];
    for (slot, &v) in out.iter_mut().zip(&vals) {
        if !v.is_finite() {
            return Err("EQ gain values must be finite numbers".to_string());
        }
        *slot = v.clamp(-EQ_MAX_DB, EQ_MAX_DB);
    }
    Ok(out)
}

/// Frees any UTF-8 C string returned by a `mystify_ios_*` function.
#[no_mangle]
pub extern "C" fn mystify_ios_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe {
            drop(CString::from_raw(ptr));
        }));
    }
}

/// Returns crate metadata (`{"version":"0.10.0","eq_bands":12,"eq_max_db":12.0}`).
#[no_mangle]
pub extern "C" fn mystify_ios_version() -> *mut c_char {
    ffi_result(|| {
        Ok(serde_json::json!({
            "version": env!("CARGO_PKG_VERSION"),
            "eq_bands": EQ_BANDS,
            "eq_max_db": EQ_MAX_DB,
        }))
    })
}

/// Registers a state-change callback invoked whenever non-playhead player state updates.
#[no_mangle]
pub extern "C" fn mystify_ios_register_waker(cb: Option<extern "C" fn()>) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if let Ok(mut slot) = WAKER_CB.lock() {
            *slot = cb;
        }
    }));
}

/// Initializes the Rust runtime, sandbox storage paths, TLS provider, locale/timezone,
/// and attempts to restore a previously stored Spotify session.
#[no_mangle]
pub extern "C" fn mystify_ios_init(
    data_dir: *const c_char,
    cache_dir: *const c_char,
    timezone_iana: *const c_char,
    accept_language: *const c_char,
) -> *mut c_char {
    ffi_result(|| {
        let data_path = PathBuf::from(read_cstr(data_dir, "data_dir")?);
        let cache_path = PathBuf::from(read_cstr(cache_dir, "cache_dir")?);
        let tz = read_optional_cstr(timezone_iana)?;
        let lang = read_optional_cstr(accept_language)?;

        std::fs::create_dir_all(&data_path).map_err(|e| format!("create data_dir failed: {e}"))?;
        std::fs::create_dir_all(&cache_path).map_err(|e| format!("create cache_dir failed: {e}"))?;

        user_data::set_data_dir_override(data_path);
        proxy::init_tls();
        if let Ok(mut slot) = IOS_TIMEZONE.lock() {
            *slot = tz;
        }
        time_zone::set_platform_lookup(ios_timezone_lookup);
        mystify_core::client::set_accept_language(lang);

        let rt = if let Some(existing) = RUNTIME.get() {
            if let Ok(mut c) = existing.cache_dir.lock() {
                *c = cache_path;
            }
            existing
        } else {
            let created = IosRuntime::create(cache_path)?;
            let _ = RUNTIME.set(created);
            RUNTIME.get().expect("runtime initialized")
        };

        let existing_status = {
            let slot = rt.session.lock().unwrap_or_else(|e| e.into_inner());
            slot.as_ref().map(|s| AuthStatusDto {
                authenticated: true,
                username: s.auth.username(),
            })
        };
        if let Some(status) = existing_status {
            return Ok(status);
        }

        match rt.rt.block_on(AuthSession::from_default()) {
            Ok(auth) => Ok(rt.install_session(auth)),
            Err(_) => Ok(AuthStatusDto {
                authenticated: false,
                username: None,
            }),
        }
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_auth_status() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let slot = rt.session.lock().unwrap_or_else(|e| e.into_inner());
        Ok(match slot.as_ref() {
            Some(s) => AuthStatusDto {
                authenticated: true,
                username: s.auth.username(),
            },
            None => AuthStatusDto {
                authenticated: false,
                username: None,
            },
        })
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_start_device_login() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let code = rt
            .rt
            .block_on(login::start_device_login(DEFAULT_SCOPES))
            .map_err(|e| format!("start_device_login failed: {e}"))?;
        Ok(DeviceCodeDto::from(code))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_poll_device_login(device_code: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let code = read_cstr(device_code, "device_code")?;
        let poll = rt
            .rt
            .block_on(login::poll_device_token(&code))
            .map_err(|e| format!("poll_device_token failed: {e}"))?;
        match poll {
            DevicePoll::Pending => Ok(DevicePollDto {
                status: "pending".to_string(),
                username: None,
            }),
            DevicePoll::SlowDown => Ok(DevicePollDto {
                status: "slow_down".to_string(),
                username: None,
            }),
            DevicePoll::Expired => Ok(DevicePollDto {
                status: "expired".to_string(),
                username: None,
            }),
            DevicePoll::Denied => Ok(DevicePollDto {
                status: "denied".to_string(),
                username: None,
            }),
            DevicePoll::Approved(mut stored) => {
                if stored.username.is_none() {
                    stored.username = rt
                        .rt
                        .block_on(login::fetch_current_username(&stored.access_token));
                }
                login::save_stored_session(&stored)
                    .map_err(|e| format!("save_stored_session failed: {e}"))?;
                let auth = rt
                    .rt
                    .block_on(AuthSession::from_default())
                    .map_err(|e| format!("session activation failed: {e}"))?;
                let status = rt.install_session(auth);
                Ok(DevicePollDto {
                    status: "authorized".to_string(),
                    username: status.username,
                })
            }
        }
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_logout() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        rt.clear_session();
        spclient::reset_format_access();
        login::logout().map_err(|e| format!("logout failed: {e}"))?;
        Ok(AuthStatusDto {
            authenticated: false,
            username: None,
        })
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_load_home(facet: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let facet = read_optional_cstr(facet)?.unwrap_or_default();
        let (_, pf, _, _) = rt.clone_clients()?;
        rt.rt
            .block_on(catalog::load_home(&pf, &facet))
            .map_err(|e| format!("load_home failed: {e}"))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_load_search(query: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let q = read_cstr(query, "query")?;
        if q.trim().is_empty() {
            return Err("search query cannot be empty".to_string());
        }
        let (_, pf, _, _) = rt.clone_clients()?;
        rt.rt
            .block_on(catalog::load_search(&pf, &q))
            .map_err(|e| format!("load_search failed: {e}"))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_load_library() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let (_, pf, _, viewer) = rt.clone_clients()?;
        rt.rt
            .block_on(catalog::load_library_v3(&pf, viewer.as_deref()))
            .map_err(|e| format!("load_library failed: {e}"))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_load_liked_songs() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let (api, _, sp, viewer) = rt.clone_clients()?;
        rt.rt
            .block_on(catalog::load_liked_songs_for(&sp, &api, viewer.as_deref()))
            .map_err(|e| format!("load_liked_songs failed: {e}"))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_load_playlist(uri: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let uri = read_cstr(uri, "uri")?;
        let (api, _, sp, viewer) = rt.clone_clients()?;
        rt.rt
            .block_on(catalog::load_playlist_for(&sp, &api, &uri, viewer.as_deref()))
            .map_err(|e| format!("load_playlist failed: {e}"))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_load_album(uri: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let uri = read_cstr(uri, "uri")?;
        let (_, pf, _, _) = rt.clone_clients()?;
        rt.rt
            .block_on(catalog::load_album(&pf, &uri))
            .map_err(|e| format!("load_album failed: {e}"))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_load_artist(uri: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let uri = read_cstr(uri, "uri")?;
        let (_, pf, _, _) = rt.clone_clients()?;
        rt.rt
            .block_on(catalog::load_artist(&pf, &uri))
            .map_err(|e| format!("load_artist failed: {e}"))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_load_lyrics(track_uri: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let uri = read_cstr(track_uri, "track_uri")?;
        let (api, _, _, _) = rt.clone_clients()?;
        rt.rt
            .block_on(lyrics::load_lyrics(&api, &uri))
            .map_err(|e| format!("load_lyrics failed: {e}"))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_track_liked(track_uri: *const c_char, liked: bool) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let uri = read_cstr(track_uri, "track_uri")?;
        let (api, _, _, _) = rt.clone_clients()?;
        let uris = vec![uri];
        if liked {
            rt.rt
                .block_on(actions::like_tracks(&api, &uris))
                .map_err(|e| format!("like_tracks failed: {e}"))?;
        } else {
            rt.rt
                .block_on(actions::unlike_tracks(&api, &uris))
                .map_err(|e| format!("unlike_tracks failed: {e}"))?;
        }
        Ok(serde_json::json!({ "liked": liked }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_are_tracks_liked(track_uris_json: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let raw = read_cstr(track_uris_json, "track_uris_json")?;
        let uris: Vec<String> =
            serde_json::from_str(&raw).map_err(|e| format!("invalid track_uris_json: {e}"))?;
        let (api, _, _, _) = rt.clone_clients()?;
        let rows = rt
            .rt
            .block_on(actions::are_in_library(&api, &uris))
            .map_err(|e| format!("are_in_library failed: {e}"))?;
        Ok(rows
            .into_iter()
            .map(|(uri, liked)| LikedEntryDto { uri, liked })
            .collect::<Vec<_>>())
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_player_snapshot() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let player = rt.clone_player()?;
        let snap: Arc<PlayerState> = player.snapshot();
        Ok(PlayerSnapshotDto::from_state(&snap))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_play_context(
    label: *const c_char,
    uri: *const c_char,
    tracks_json: *const c_char,
    start_index: usize,
) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let player = rt.clone_player()?;
        let label = read_cstr(label, "label")?;
        let uri = read_cstr(uri, "uri")?;
        let raw_tracks = read_cstr(tracks_json, "tracks_json")?;
        let tracks: Vec<Track> =
            serde_json::from_str(&raw_tracks).map_err(|e| format!("invalid tracks_json: {e}"))?;
        if tracks.is_empty() {
            return Err("cannot play an empty track list".to_string());
        }
        let clamped = start_index.min(tracks.len() - 1);
        player.play_context(label, uri, tracks, clamped);
        Ok(serde_json::json!({ "started": clamped }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_play_track(track_json: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let player = rt.clone_player()?;
        let raw = read_cstr(track_json, "track_json")?;
        let track: Track =
            serde_json::from_str(&raw).map_err(|e| format!("invalid track_json: {e}"))?;
        player.play_track(track);
        Ok(serde_json::json!({ "started": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_toggle_pause() -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.toggle_pause();
        Ok(serde_json::json!({ "ok": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_paused(paused: bool) -> *mut c_char {
    ffi_result(|| {
        runtime()?
            .clone_player()?
            .send(PlayerCommand::SetPaused(paused));
        Ok(serde_json::json!({ "paused": paused }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_next() -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.next();
        Ok(serde_json::json!({ "ok": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_previous() -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.previous();
        Ok(serde_json::json!({ "ok": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_seek_ms(position_ms: u64) -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.seek_ms(position_ms);
        Ok(serde_json::json!({ "position_ms": position_ms }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_shuffle(enabled: bool) -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.set_shuffle(enabled);
        Ok(serde_json::json!({ "shuffle": enabled }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_cycle_repeat() -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.cycle_repeat();
        Ok(serde_json::json!({ "ok": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_volume(volume: f32) -> *mut c_char {
    ffi_result(|| {
        let clamped = if volume.is_finite() {
            volume.clamp(0.0, 1.0)
        } else {
            return Err("volume must be finite".to_string());
        };
        runtime()?.clone_player()?.set_volume(clamped);
        Ok(serde_json::json!({ "volume": clamped }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_add_to_queue(track_json: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(track_json, "track_json")?;
        let track: Track =
            serde_json::from_str(&raw).map_err(|e| format!("invalid track_json: {e}"))?;
        runtime()?.clone_player()?.add_to_queue(track);
        Ok(serde_json::json!({ "queued": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_play_next(track_json: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(track_json, "track_json")?;
        let track: Track =
            serde_json::from_str(&raw).map_err(|e| format!("invalid track_json: {e}"))?;
        runtime()?.clone_player()?.play_next(track);
        Ok(serde_json::json!({ "play_next": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_play_upcoming(index: usize) -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.play_upcoming(index);
        Ok(serde_json::json!({ "index": index }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_clear_queue() -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.send(PlayerCommand::ClearQueue);
        Ok(serde_json::json!({ "cleared": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_audio_quality(quality: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(quality, "quality")?;
        let parsed = parse_audio_quality(&raw)?;
        spclient::set_audio_quality(parsed);
        Ok(serde_json::json!({ "quality": quality_label(parsed) }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_get_audio_quality() -> *mut c_char {
    ffi_result(|| {
        let q = spclient::audio_quality();
        Ok(serde_json::json!({ "quality": quality_label(q) }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_equalizer(enabled: bool, gains_json: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(gains_json, "gains_json")?;
        let gains = parse_eq_gains(&raw)?;
        let player = runtime()?.clone_player()?;
        player.send(PlayerCommand::SetEqualizer { enabled, gains });
        Ok(serde_json::json!({ "enabled": enabled, "gains": gains }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_crossfade(gapless: bool, crossfade_ms: u64) -> *mut c_char {
    ffi_result(|| {
        let clamped = crossfade_ms.min(MAX_CROSSFADE_MS);
        let player = runtime()?.clone_player()?;
        player.send(PlayerCommand::SetTransitions {
            gapless,
            crossfade_ms: clamped,
        });
        Ok(serde_json::json!({ "gapless": gapless, "crossfade_ms": clamped }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_stop() -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.stop();
        Ok(serde_json::json!({ "stopped": true }))
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    fn take_json(ptr: *mut c_char) -> Value {
        assert!(!ptr.is_null());
        let text = unsafe { CStr::from_ptr(ptr) }.to_str().unwrap().to_owned();
        mystify_ios_free_string(ptr);
        serde_json::from_str(&text).unwrap()
    }

    #[test]
    fn version_returns_valid_envelope() {
        let v = take_json(mystify_ios_version());
        assert_eq!(v["ok"], true);
        assert_eq!(v["data"]["eq_bands"], EQ_BANDS);
        assert!(v["data"]["version"].as_str().is_some_and(|s| !s.is_empty()));
    }

    #[test]
    fn null_pointers_return_error_envelope_without_panicking() {
        let v = take_json(mystify_ios_set_audio_quality(std::ptr::null()));
        assert_eq!(v["ok"], false);
        assert!(v["error"].as_str().unwrap().contains("null pointer"));
        mystify_ios_free_string(std::ptr::null_mut());
    }

    #[test]
    fn quality_parser_handles_all_tiers_and_rejects_unknown() {
        for (input, expected) in [
            ("auto", AudioQuality::Auto),
            ("lossless", AudioQuality::Lossless),
            ("very_high", AudioQuality::VeryHigh),
            ("high", AudioQuality::High),
            ("normal", AudioQuality::Normal),
            ("low", AudioQuality::Low),
        ] {
            let parsed = parse_audio_quality(input).unwrap();
            assert_eq!(parsed, expected);
            assert_eq!(quality_label(parsed), input);
        }
        assert!(parse_audio_quality("ultra-fake").is_err());
    }

    #[test]
    fn eq_gains_validates_band_count_and_clamps_range() {
        assert!(parse_eq_gains("[0.0, 1.0]").is_err());
        let raw = serde_json::to_string(&vec![25.0f32; EQ_BANDS]).unwrap();
        let parsed = parse_eq_gains(&raw).unwrap();
        assert_eq!(parsed, [EQ_MAX_DB; EQ_BANDS]);
    }

    #[test]
    fn snapshot_dto_serializes_default_player_state() {
        let state = PlayerState::default();
        let dto = PlayerSnapshotDto::from_state(&state);
        assert_eq!(dto.repeat, "off");
        assert!(!dto.playing);
        let serialized = serde_json::to_value(&dto).unwrap();
        assert_eq!(serialized["repeat"], "off");
        assert_eq!(serialized["queued_count"], 0);
    }

    #[test]
    fn init_sets_sandbox_dirs_timezone_and_handles_signed_out_state() {
        let tmp = tempfile::tempdir().unwrap();
        let data = CString::new(tmp.path().join("data").to_string_lossy().as_ref()).unwrap();
        let cache = CString::new(tmp.path().join("cache").to_string_lossy().as_ref()).unwrap();
        let tz = CString::new("Asia/Jakarta").unwrap();
        let lang = CString::new("id-ID,id;q=0.9").unwrap();

        let v = take_json(mystify_ios_init(
            data.as_ptr(),
            cache.as_ptr(),
            tz.as_ptr(),
            lang.as_ptr(),
        ));
        assert_eq!(v["ok"], true);
        assert_eq!(ios_timezone_lookup().as_deref(), Some("Asia/Jakarta"));
        assert!(tmp.path().join("data").is_dir());
        assert!(tmp.path().join("cache").is_dir());

        let q_set = CString::new("lossless").unwrap();
        let v_set = take_json(mystify_ios_set_audio_quality(q_set.as_ptr()));
        assert_eq!(v_set["ok"], true);
        assert_eq!(v_set["data"]["quality"], "lossless");
        let v_get = take_json(mystify_ios_get_audio_quality());
        assert_eq!(v_get["data"]["quality"], "lossless");
    }
}
