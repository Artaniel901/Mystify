//! C-ABI bridge exposing Mystify's Rust Spotify core, audio decoder, playback
//! engine, Spotify Connect receiver/controller, and Spotify Jam to SwiftUI iOS.
//!
//! Every exported function returns a heap-allocated UTF-8 JSON C string of the
//! form `{"ok":true,"data":...}` or `{"ok":false,"error":"..."}` that the caller
//! must release with [`mystify_ios_free_string`]. All entry points are wrapped in
//! `catch_unwind` so Rust panics can never unwind across the C FFI boundary.

mod connect;

use connect::{ConnectHandle, JamStateDto};
use mystify_audio::eq::{EqConfig, EqEffect, PITCH_MAX_SEMITONES, PRO_FREQ};
use mystify_core::catalog::{self, Track};
use mystify_core::friends;
use mystify_core::jam::{self, JamClient, JamJoinMode, JamSession};
use mystify_core::login::{self, DeviceCode, DevicePoll, DEFAULT_SCOPES};
use mystify_core::proxy::{self, ProxySettings};
use mystify_core::releases;
use mystify_core::spclient::{self, AudioQuality};
use mystify_core::{actions, lyrics, time_zone, user_data, ApiClient, AudioCache, AuthSession, Pathfinder, SpClient};
use mystify_player::{
    AbRepeat, AbRepeatAction, Player, PlayerCommand, PlayerState, RepeatMode, ShuffleMode, UpcomingSource,
    EQ_BANDS, EQ_MAX_DB,
};
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{SystemTime, UNIX_EPOCH};

const DEFAULT_AUDIO_CACHE_MB: u64 = 512;
const MAX_CROSSFADE_MS: u64 = 12_000;

static RUNTIME: OnceLock<IosRuntime> = OnceLock::new();
static IOS_TIMEZONE: Mutex<Option<String>> = Mutex::new(None);
static IOS_DEVICE_NAME: Mutex<Option<String>> = Mutex::new(None);
static WAKER_CB: Mutex<Option<extern "C" fn()>> = Mutex::new(None);

fn trigger_waker() {
    if let Ok(guard) = WAKER_CB.lock() {
        if let Some(cb) = *guard {
            cb();
        }
    }
}

fn current_device_name() -> String {
    IOS_DEVICE_NAME
        .lock()
        .ok()
        .and_then(|g| g.clone())
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| "iPhone".to_string())
}

struct ActiveSession {
    auth: AuthSession,
    api: ApiClient,
    pf: Pathfinder,
    sp: SpClient,
    cache: AudioCache,
    player: Player,
    connect: ConnectHandle,
}

struct IosRuntime {
    rt: tokio::runtime::Runtime,
    cache_dir: Mutex<PathBuf>,
    cache_limit_mb: Mutex<u64>,
    session: Mutex<Option<ActiveSession>>,
}

impl IosRuntime {
    fn create(cache_dir: PathBuf) -> Result<Self, String> {
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(3)
            .thread_name("mystify-ios-rt")
            .enable_all()
            .build()
            .map_err(|e| format!("failed to build tokio runtime: {e}"))?;
        Ok(Self {
            rt,
            cache_dir: Mutex::new(cache_dir),
            cache_limit_mb: Mutex::new(DEFAULT_AUDIO_CACHE_MB),
            session: Mutex::new(None),
        })
    }

    fn install_session(&self, auth: AuthSession) -> AuthStatusDto {
        let cache_dir = self
            .cache_dir
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        let limit_mb = *self.cache_limit_mb.lock().unwrap_or_else(|e| e.into_inner());
        let cache = AudioCache::new(cache_dir.join("audio"), limit_mb.saturating_mul(1024 * 1024));
        let api = ApiClient::from_session(&auth);
        let pf = Pathfinder::new(api.clone());
        let sp = SpClient::new(api.clone());
        let player = Player::spawn_with(auth.clone(), cache.clone());
        player.set_waker(trigger_waker);

        let local_id = user_data::stable_device_id();
        let device_name = current_device_name();
        let wake: Arc<dyn Fn() + Send + Sync> = Arc::new(trigger_waker);
        let connect = ConnectHandle::spawn(
            &self.rt,
            auth.clone(),
            api.clone(),
            pf.clone(),
            sp.clone(),
            player.clone(),
            local_id,
            device_name,
            wake,
        );

        let username = auth.username();
        let mut slot = self.session.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(prev) = slot.take() {
            prev.connect.shutdown();
            prev.player.stop();
        }
        *slot = Some(ActiveSession {
            auth,
            api,
            pf,
            sp,
            cache,
            player,
            connect,
        });
        AuthStatusDto {
            authenticated: true,
            username,
        }
    }

    fn clear_session(&self) {
        let mut slot = self.session.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(prev) = slot.take() {
            prev.connect.shutdown();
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
    pub ab_repeat_mode: String,
    pub ab_start_ms: u64,
    pub ab_end_ms: u64,
    pub ab_repeat_available: bool,
}

impl PlayerSnapshotDto {
    pub fn from_state(state: &PlayerState) -> Self {
        let repeat = match state.repeat {
            RepeatMode::Off => "off",
            RepeatMode::Context => "context",
            RepeatMode::Track => "track",
        }
        .to_string();
        let (ab_repeat_mode, ab_start_ms, ab_end_ms) = match state.ab_repeat {
            AbRepeat::Off => ("off".to_string(), 0, 0),
            AbRepeat::Start(a) => ("start".to_string(), a, 0),
            AbRepeat::Active { start_ms, end_ms } => ("active".to_string(), start_ms, end_ms),
        };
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
            ab_repeat_mode,
            ab_start_ms,
            ab_end_ms,
            ab_repeat_available: state.ab_repeat_available,
        }
    }
}

#[derive(Serialize, Deserialize, Debug)]
struct LikedEntryDto {
    uri: String,
    liked: bool,
}

#[derive(Serialize, Deserialize, Debug)]
pub struct EqConfigDto {
    pub enabled: bool,
    pub gains: Vec<f32>,
    #[serde(default)]
    pub auto_preamp: bool,
    #[serde(default)]
    pub preamp_db: f32,
    #[serde(default)]
    pub effect_index: usize,
    #[serde(default)]
    pub pitch_semitones: f32,
    #[serde(default)]
    pub pitch_current_only: bool,
}

#[derive(Serialize, Deserialize, Debug)]
pub struct PlaybackOptionsDto {
    pub smart_crossfade: Option<bool>,
    pub manual_crossfade: Option<bool>,
    pub keep_queue: Option<bool>,
    pub pause_on_disconnect: Option<bool>,
    pub auto_advance: Option<bool>,
}

#[derive(Serialize, Deserialize, Debug)]
pub struct FriendActivityDto {
    pub user_name: String,
    pub user_uri: String,
    pub user_image: String,
    pub track_name: String,
    pub track_uri: String,
    pub artist_name: String,
    pub album_name: String,
    pub album_image: String,
    pub context_name: String,
    pub context_uri: String,
    pub timestamp_ms: u64,
    pub playing: bool,
    pub age_label: String,
}

#[derive(Serialize, Deserialize, Debug)]
pub struct CacheStatsDto {
    pub audio_bytes: u64,
    pub max_bytes: u64,
    pub file_count: usize,
}

#[derive(Serialize, Deserialize, Debug)]
pub struct JamPreviewDto {
    pub token: String,
    pub session: JamSession,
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

pub fn parse_shuffle_mode(raw: &str) -> Result<ShuffleMode, String> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "random" => Ok(ShuffleMode::Random),
        "balanced" => Ok(ShuffleMode::Balanced),
        "fresh" => Ok(ShuffleMode::Fresh),
        "smart" => Ok(ShuffleMode::Smart),
        other => Err(format!("unsupported shuffle mode: {other}")),
    }
}

pub fn parse_ab_action(raw: &str) -> Result<AbRepeatAction, String> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "set_start" | "a" => Ok(AbRepeatAction::SetStart),
        "set_end" | "b" => Ok(AbRepeatAction::SetEnd),
        "clear" | "off" => Ok(AbRepeatAction::Clear),
        other => Err(format!("unsupported A-B repeat action: {other}")),
    }
}

pub fn parse_eq_gains(json_str: &str) -> Result<[f32; EQ_BANDS], String> {
    let vals: Vec<f32> = serde_json::from_str(json_str).map_err(|e| format!("invalid EQ gains JSON: {e}"))?;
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

pub fn parse_eq_config(json_str: &str) -> Result<EqConfig, String> {
    let dto: EqConfigDto = serde_json::from_str(json_str).map_err(|e| format!("invalid EqConfig JSON: {e}"))?;
    if dto.gains.len() != 12 && dto.gains.len() != 6 {
        return Err(format!("expected 6 or 12 EQ bands, got {}", dto.gains.len()));
    }
    if dto.gains.iter().any(|v| !v.is_finite()) || !dto.preamp_db.is_finite() || !dto.pitch_semitones.is_finite() {
        return Err("EQ, preamp, and pitch values must be finite numbers".to_string());
    }
    let mut cfg = if dto.gains.len() == 6 {
        let mut basic = [0.0f32; 6];
        for (slot, &v) in basic.iter_mut().zip(&dto.gains) {
            *slot = v.clamp(-EQ_MAX_DB, EQ_MAX_DB);
        }
        EqConfig::basic(dto.enabled, basic)
    } else {
        let mut pro = [0.0f32; 12];
        for (slot, &v) in pro.iter_mut().zip(&dto.gains) {
            *slot = v.clamp(-EQ_MAX_DB, EQ_MAX_DB);
        }
        EqConfig {
            enabled: dto.enabled,
            gains: pro,
            ..Default::default()
        }
    };
    cfg.preamp = if dto.auto_preamp {
        None
    } else {
        Some(dto.preamp_db.clamp(-18.0, 6.0))
    };
    cfg.effect = EqEffect::from_index(dto.effect_index);
    cfg.pitch_semitones = dto.pitch_semitones.clamp(-PITCH_MAX_SEMITONES, PITCH_MAX_SEMITONES);
    cfg.pitch_current_only = dto.pitch_current_only;
    Ok(cfg)
}

fn dir_size_and_count(dir: &Path) -> (u64, usize) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return (0, 0);
    };
    let mut bytes = 0u64;
    let mut count = 0usize;
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() {
            let (b, c) = dir_size_and_count(&path);
            bytes = bytes.saturating_add(b);
            count = count.saturating_add(c);
        } else if let Ok(meta) = entry.metadata() {
            bytes = bytes.saturating_add(meta.len());
            count = count.saturating_add(1);
        }
    }
    (bytes, count)
}

fn update_jam_cache(
    jam_arc: &Arc<Mutex<JamStateDto>>,
    session: Option<JamSession>,
    invite_url: Option<String>,
    username: Option<&str>,
) -> JamStateDto {
    let dto = match session {
        Some(s) => {
            let is_host = s.is_session_owner
                || s.host_member()
                    .zip(username)
                    .is_some_and(|(h, u)| h.username.eq_ignore_ascii_case(u) || h.id.eq_ignore_ascii_case(u));
            let count = s.session_members.len();
            let invite = invite_url.or_else(|| s.share_url());
            JamStateDto {
                active: true,
                session: Some(s),
                invite_url: invite,
                is_host,
                member_count: count,
                last_reason: None,
            }
        }
        None => JamStateDto::default(),
    };
    if let Ok(mut guard) = jam_arc.lock() {
        *guard = dto.clone();
    }
    trigger_waker();
    dto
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

/// Returns crate metadata (`version`, EQ constants, DSP effects, Connect device ID).
#[no_mangle]
pub extern "C" fn mystify_ios_version() -> *mut c_char {
    ffi_result(|| {
        Ok(json!({
            "version": env!("CARGO_PKG_VERSION"),
            "ios_build": "2.0",
            "eq_bands": 12,
            "eq_basic_bands": EQ_BANDS,
            "eq_max_db": EQ_MAX_DB,
            "pro_frequencies": PRO_FREQ,
            "pitch_max_semitones": PITCH_MAX_SEMITONES,
            "effects": EqEffect::ALL.iter().map(|e| e.label()).collect::<Vec<_>>(),
        }))
    })
}

/// Registers a state-change callback invoked whenever non-playhead player, Connect, or Jam state updates.
#[no_mangle]
pub extern "C" fn mystify_ios_register_waker(cb: Option<extern "C" fn()>) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if let Ok(mut slot) = WAKER_CB.lock() {
            *slot = cb;
        }
    }));
}

/// Sets the human-readable device name reported to Spotify Connect (call before `mystify_ios_init`).
#[no_mangle]
pub extern "C" fn mystify_ios_set_device_name(name: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(name, "name")?;
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            return Err("device name cannot be empty".to_string());
        }
        if let Ok(mut slot) = IOS_DEVICE_NAME.lock() {
            *slot = Some(trimmed.to_string());
        }
        Ok(json!({ "device_name": trimmed }))
    })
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

/* ==================== Catalog & Discovery ==================== */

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
pub extern "C" fn mystify_ios_load_whats_new() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let (_, pf, _, viewer) = rt.clone_clients()?;
        let now_secs = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or(0);
        let sixty_days_ago_ms = now_secs.saturating_sub(60 * 86_400).saturating_mul(1000);
        let since = format!("{}", sixty_days_ago_ms);
        rt.rt
            .block_on(releases::load_new_releases(&pf, viewer.as_deref(), &since))
            .map_err(|e| format!("load_whats_new failed: {e}"))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_load_friends() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let (api, _, _, _) = rt.clone_clients()?;
        let list = rt
            .rt
            .block_on(friends::load_friend_activity(&api))
            .map_err(|e| format!("load_friends failed: {e}"))?;
        let now_ms = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_millis() as u64)
            .unwrap_or(0);
        let out: Vec<FriendActivityDto> = list
            .into_iter()
            .map(|item| FriendActivityDto {
                user_name: item.user.name,
                user_uri: item.user.uri,
                user_image: item.user.image_url,
                track_name: item.track.name,
                track_uri: item.track.uri,
                artist_name: item.track.artist_name,
                album_name: item.track.album_name,
                album_image: item.track.image_url,
                context_name: item.context.name,
                context_uri: item.context.uri,
                timestamp_ms: item.timestamp,
                playing: item.playing || friends::is_listening_now(item.timestamp, now_ms),
                age_label: friends::format_activity_age(item.timestamp, now_ms),
            })
            .collect();
        Ok(out)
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
        Ok(json!({ "liked": liked }))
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

/* ==================== Spotify Connect ==================== */

#[no_mangle]
pub extern "C" fn mystify_ios_connect_state() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        rt.with_session(|s| Ok(s.connect.snapshot()))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_connect_refresh() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        rt.with_session(|s| {
            s.connect.refresh();
            Ok(json!({ "ok": true }))
        })
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_connect_transfer(target_device_id: *const c_char, paused: bool) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let target = read_cstr(target_device_id, "target_device_id")?;
        rt.with_session(|s| {
            s.connect.transfer(target, paused);
            Ok(json!({ "ok": true }))
        })
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_connect_remote_command(
    action: *const c_char,
    arg_str: *const c_char,
    arg_num: i64,
) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let action = read_cstr(action, "action")?;
        let arg = read_optional_cstr(arg_str)?.unwrap_or_default();
        rt.with_session(|s| {
            let snap = s.connect.snapshot();
            let target = snap.active_device_id.clone();
            if target.is_empty() {
                return Err("no active Spotify Connect device".to_string());
            }
            match action.as_str() {
                "pause" => s.connect.remote_command(target, json!({ "endpoint": "pause" })),
                "resume" => s.connect.remote_command(target, json!({ "endpoint": "resume" })),
                "next" => s.connect.remote_command(target, json!({ "endpoint": "skip_next" })),
                "previous" => s.connect.remote_command(target, json!({ "endpoint": "skip_prev" })),
                "seek" => {
                    let ms = arg_num.max(0) as u64;
                    s.connect
                        .remote_command(target, json!({ "endpoint": "seek_to", "value": ms, "position": ms }));
                }
                "shuffle" => {
                    s.connect.remote_command(
                        target,
                        json!({ "endpoint": "set_shuffling_context", "value": arg_num != 0 }),
                    );
                }
                "repeat" => {
                    let (track, ctx) = match arg.as_str() {
                        "track" => (true, false),
                        "context" => (false, true),
                        _ => (false, false),
                    };
                    s.connect.remote_command(
                        target.clone(),
                        json!({ "endpoint": "set_repeating_track", "value": track }),
                    );
                    s.connect.remote_command(
                        target,
                        json!({ "endpoint": "set_repeating_context", "value": ctx }),
                    );
                }
                "volume" => {
                    let target_vol = if !arg.is_empty() { arg } else { target };
                    let vol = (arg_num.clamp(0, 100) as f32) / 100.0;
                    s.connect.set_volume(target_vol, vol);
                }
                "queue" | "play_next" => {
                    if arg.is_empty() {
                        return Err("missing track URI for remote queue".to_string());
                    }
                    let ep = if action == "play_next" {
                        "play_as_next_in_queue"
                    } else {
                        "add_to_queue"
                    };
                    s.connect
                        .remote_command(target, json!({ "endpoint": ep, "track": { "uri": arg } }));
                }
                other => return Err(format!("unknown remote action: {other}")),
            }
            Ok(json!({ "ok": true }))
        })
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_connect_remote_play(
    target_device_id: *const c_char,
    context_uri: *const c_char,
    track_uri: *const c_char,
) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let target_override = read_optional_cstr(target_device_id)?;
        let ctx_uri = read_optional_cstr(context_uri)?;
        let track_uri = read_cstr(track_uri, "track_uri")?;
        rt.with_session(|s| {
            let target = target_override.unwrap_or_else(|| s.connect.snapshot().active_device_id);
            if target.is_empty() {
                return Err("no target device available".to_string());
            }
            let effective_ctx = ctx_uri
                .filter(|u| !u.is_empty() && !u.starts_with("mystify:"))
                .unwrap_or_else(|| track_uri.clone());
            s.connect.remote_command(
                target,
                json!({
                    "endpoint": "play",
                    "context": {
                        "uri": effective_ctx,
                        "url": format!("context://{effective_ctx}"),
                    },
                    "options": {
                        "skip_to": { "track_uri": track_uri }
                    }
                }),
            );
            Ok(json!({ "ok": true }))
        })
    })
}

/* ==================== Spotify Jam ==================== */

#[no_mangle]
pub extern "C" fn mystify_ios_jam_state() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        rt.with_session(|s| {
            let state = s.connect.jam_state.lock().unwrap_or_else(|e| e.into_inner()).clone();
            Ok(state)
        })
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_jam_refresh() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let (api, local_id, conn_id, username, jam_arc) = rt.with_session(|s| {
            let (lid, cid) = s.connect.connection_ids();
            Ok((
                s.api.clone(),
                lid,
                cid,
                s.auth.username(),
                s.connect.jam_state.clone(),
            ))
        })?;
        let client = JamClient::new(api);
        let session = rt
            .rt
            .block_on(client.current_session(Some(&local_id), conn_id.as_deref()))
            .map_err(|e| format!("{e}"))?;
        let invite = match &session {
            Some(s) => rt.rt.block_on(client.generate_invite_link(s)),
            None => None,
        };
        Ok(update_jam_cache(&jam_arc, session, invite, username.as_deref()))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_jam_start() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let (api, local_id, conn_id, username, jam_arc) = rt.with_session(|s| {
            let (lid, cid) = s.connect.connection_ids();
            Ok((
                s.api.clone(),
                lid,
                cid,
                s.auth.username(),
                s.connect.jam_state.clone(),
            ))
        })?;
        let client = JamClient::new(api);
        let session = rt
            .rt
            .block_on(client.start_session(&local_id, conn_id.as_deref()))
            .map_err(|e| format!("{e}"))?;
        let invite = rt.rt.block_on(client.generate_invite_link(&session));
        Ok(update_jam_cache(&jam_arc, Some(session), invite, username.as_deref()))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_jam_preview(input: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let raw = read_cstr(input, "input")?;
        let (api, _, conn_id) = rt.with_session(|s| {
            let (lid, cid) = s.connect.connection_ids();
            Ok((s.api.clone(), lid, cid))
        })?;
        let token = rt
            .rt
            .block_on(jam::resolve_jam_token(&raw))
            .map_err(|e| format!("{e}"))?;
        let client = JamClient::new(api);
        let session = rt
            .rt
            .block_on(client.session_info(&token, conn_id.as_deref()))
            .map_err(|e| format!("{e}"))?;
        Ok(JamPreviewDto { token, session })
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_jam_join(token: *const c_char, mode: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let raw_token = read_cstr(token, "token")?;
        let mode_str = read_optional_cstr(mode)?.unwrap_or_else(|| "listen_and_control".to_string());
        let join_mode = match mode_str.trim().to_ascii_lowercase().as_str() {
            "control_only" | "control" => JamJoinMode::ControlOnly,
            _ => JamJoinMode::ListenAndControl,
        };
        let (api, local_id, conn_id, username, jam_arc) = rt.with_session(|s| {
            let (lid, cid) = s.connect.connection_ids();
            Ok((
                s.api.clone(),
                lid,
                cid,
                s.auth.username(),
                s.connect.jam_state.clone(),
            ))
        })?;
        let resolved_token = rt
            .rt
            .block_on(jam::resolve_jam_token(&raw_token))
            .unwrap_or(raw_token);
        let client = JamClient::new(api);
        let outcome = rt
            .rt
            .block_on(client.join_session(&resolved_token, &local_id, join_mode, conn_id.as_deref()))
            .map_err(|e| format!("{e}"))?;
        let invite = rt.rt.block_on(client.generate_invite_link(&outcome.session));
        let state = update_jam_cache(&jam_arc, Some(outcome.session), invite, username.as_deref());
        Ok(json!({
            "state": state,
            "fell_back_to_control": outcome.fell_back_to_control,
        }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_jam_leave() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let (api, local_id, conn_id, session_id, jam_arc) = rt.with_session(|s| {
            let (lid, cid) = s.connect.connection_ids();
            let sid = s
                .connect
                .jam_state
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .session
                .as_ref()
                .map(|j| j.session_id.clone())
                .unwrap_or_default();
            Ok((s.api.clone(), lid, cid, sid, s.connect.jam_state.clone()))
        })?;
        if !session_id.is_empty() {
            let client = JamClient::new(api);
            rt.rt
                .block_on(client.leave_session(&session_id, Some(&local_id), conn_id.as_deref()))
                .map_err(|e| format!("{e}"))?;
        }
        Ok(update_jam_cache(&jam_arc, None, None, None))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_jam_end() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let (api, local_id, conn_id, session_id, jam_arc) = rt.with_session(|s| {
            let (lid, cid) = s.connect.connection_ids();
            let sid = s
                .connect
                .jam_state
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .session
                .as_ref()
                .map(|j| j.session_id.clone())
                .unwrap_or_default();
            Ok((s.api.clone(), lid, cid, sid, s.connect.jam_state.clone()))
        })?;
        if !session_id.is_empty() {
            let client = JamClient::new(api);
            rt.rt
                .block_on(client.end_session(&session_id, Some(&local_id), conn_id.as_deref()))
                .map_err(|e| format!("{e}"))?;
        }
        Ok(update_jam_cache(&jam_arc, None, None, None))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_jam_kick(member_id: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let mid = read_cstr(member_id, "member_id")?;
        let (api, local_id, conn_id, session_id) = rt.with_session(|s| {
            let (lid, cid) = s.connect.connection_ids();
            let sid = s
                .connect
                .jam_state
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .session
                .as_ref()
                .map(|j| j.session_id.clone())
                .ok_or_else(|| "no active Jam session".to_string())?;
            Ok((s.api.clone(), lid, cid, sid))
        })?;
        let client = JamClient::new(api);
        rt.rt
            .block_on(client.kick_member(&session_id, &mid, Some(&local_id), conn_id.as_deref()))
            .map_err(|e| format!("{e}"))?;
        Ok(json!({ "kicked": mid }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_jam_set_queue_only(queue_only: bool) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let (api, conn_id) = rt.with_session(|s| {
            let (_, cid) = s.connect.connection_ids();
            Ok((s.api.clone(), cid))
        })?;
        let client = JamClient::new(api);
        rt.rt
            .block_on(client.set_queue_only_mode(queue_only, conn_id.as_deref()))
            .map_err(|e| format!("{e}"))?;
        Ok(json!({ "queue_only": queue_only }))
    })
}

/* ==================== Player, Audio DSP & Transitions ==================== */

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
        Ok(json!({ "started": clamped }))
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
        Ok(json!({ "started": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_toggle_pause() -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.toggle_pause();
        Ok(json!({ "ok": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_paused(paused: bool) -> *mut c_char {
    ffi_result(|| {
        runtime()?
            .clone_player()?
            .send(PlayerCommand::SetPaused(paused));
        Ok(json!({ "paused": paused }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_next() -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.next();
        Ok(json!({ "ok": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_previous() -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.previous();
        Ok(json!({ "ok": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_seek_ms(position_ms: u64) -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.seek_ms(position_ms);
        Ok(json!({ "position_ms": position_ms }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_shuffle(enabled: bool) -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.set_shuffle(enabled);
        Ok(json!({ "shuffle": enabled }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_shuffle_mode(mode: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(mode, "mode")?;
        let parsed = parse_shuffle_mode(&raw)?;
        runtime()?
            .clone_player()?
            .send(PlayerCommand::SetShuffleMode(parsed));
        Ok(json!({ "mode": raw }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_cycle_repeat() -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.cycle_repeat();
        Ok(json!({ "ok": true }))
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
        Ok(json!({ "volume": clamped }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_add_to_queue(track_json: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(track_json, "track_json")?;
        let track: Track =
            serde_json::from_str(&raw).map_err(|e| format!("invalid track_json: {e}"))?;
        runtime()?.clone_player()?.add_to_queue(track);
        Ok(json!({ "queued": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_play_next(track_json: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(track_json, "track_json")?;
        let track: Track =
            serde_json::from_str(&raw).map_err(|e| format!("invalid track_json: {e}"))?;
        runtime()?.clone_player()?.play_next(track);
        Ok(json!({ "play_next": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_play_upcoming(index: usize) -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.play_upcoming(index);
        Ok(json!({ "index": index }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_clear_queue() -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.send(PlayerCommand::ClearQueue);
        Ok(json!({ "cleared": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_audio_quality(quality: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(quality, "quality")?;
        let parsed = parse_audio_quality(&raw)?;
        spclient::set_audio_quality(parsed);
        Ok(json!({ "quality": quality_label(parsed) }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_get_audio_quality() -> *mut c_char {
    ffi_result(|| {
        let q = spclient::audio_quality();
        Ok(json!({ "quality": quality_label(q) }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_equalizer(enabled: bool, gains_json: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(gains_json, "gains_json")?;
        let gains = parse_eq_gains(&raw)?;
        let player = runtime()?.clone_player()?;
        player.send(PlayerCommand::SetEqualizer { enabled, gains });
        Ok(json!({ "enabled": enabled, "gains": gains }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_eq_config(config_json: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(config_json, "config_json")?;
        let cfg = parse_eq_config(&raw)?;
        let player = runtime()?.clone_player()?;
        player.equalizer().configure(cfg);
        Ok(json!({
            "enabled": cfg.enabled,
            "preamp_db": player.equalizer().preamp_db(),
            "effect": cfg.effect.label(),
            "pitch_semitones": cfg.pitch_semitones,
        }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_loudness(enabled: bool, target_lufs: f32) -> *mut c_char {
    ffi_result(|| {
        let player = runtime()?.clone_player()?;
        if enabled {
            if !target_lufs.is_finite() {
                return Err("target_lufs must be finite".to_string());
            }
            let clamped = target_lufs.clamp(-24.0, -6.0);
            player.set_level(Some(clamped));
            Ok(json!({ "enabled": true, "lufs": clamped }))
        } else {
            player.set_level(None);
            Ok(json!({ "enabled": false, "lufs": null }))
        }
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
        Ok(json!({ "gapless": gapless, "crossfade_ms": clamped }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_playback_options(options_json: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(options_json, "options_json")?;
        let opts: PlaybackOptionsDto =
            serde_json::from_str(&raw).map_err(|e| format!("invalid options_json: {e}"))?;
        let player = runtime()?.clone_player()?;
        if let Some(v) = opts.smart_crossfade {
            player.send(PlayerCommand::SetSmartCrossfade(v));
        }
        if let Some(v) = opts.manual_crossfade {
            player.send(PlayerCommand::SetManualCrossfade(v));
        }
        if let Some(v) = opts.keep_queue {
            player.send(PlayerCommand::SetKeepQueue(v));
        }
        if let Some(v) = opts.pause_on_disconnect {
            player.send(PlayerCommand::SetPauseOnDisconnect(v));
        }
        if let Some(v) = opts.auto_advance {
            player.set_auto_advance(v);
        }
        Ok(json!({ "ok": true }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_ab_repeat(action: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(action, "action")?;
        let act = parse_ab_action(&raw)?;
        let player = runtime()?.clone_player()?;
        let gen = player.snapshot().playback_generation;
        player.send(PlayerCommand::SetAbRepeat {
            generation: gen,
            action: act,
        });
        Ok(json!({ "action": raw }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_sleep_at_end(enabled: bool) -> *mut c_char {
    ffi_result(|| {
        runtime()?
            .clone_player()?
            .send(PlayerCommand::SleepAtEnd(enabled));
        Ok(json!({ "sleep_at_end": enabled }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_stop() -> *mut c_char {
    ffi_result(|| {
        runtime()?.clone_player()?.stop();
        Ok(json!({ "stopped": true }))
    })
}

/* ==================== Storage & Proxy ==================== */

#[no_mangle]
pub extern "C" fn mystify_ios_cache_stats() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let audio_dir = rt
            .cache_dir
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .join("audio");
        let max_bytes = rt
            .with_session(|s| Ok(s.cache.max_bytes()))
            .unwrap_or_else(|_| {
                (*rt.cache_limit_mb.lock().unwrap_or_else(|e| e.into_inner()))
                    .saturating_mul(1024 * 1024)
            });
        let (audio_bytes, file_count) = dir_size_and_count(&audio_dir);
        Ok(CacheStatsDto {
            audio_bytes,
            max_bytes,
            file_count,
        })
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_clear_cache() -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let audio_dir = rt
            .cache_dir
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .join("audio");
        let mut removed = 0usize;
        if let Ok(entries) = std::fs::read_dir(&audio_dir) {
            for entry in entries.flatten() {
                let path = entry.path();
                if path.is_file() && std::fs::remove_file(&path).is_ok() {
                    removed += 1;
                }
            }
        }
        Ok(json!({ "removed_files": removed }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_cache_limit_mb(limit_mb: u64) -> *mut c_char {
    ffi_result(|| {
        let rt = runtime()?;
        let clamped = limit_mb.clamp(64, 8192);
        *rt.cache_limit_mb.lock().unwrap_or_else(|e| e.into_inner()) = clamped;
        let bytes = clamped.saturating_mul(1024 * 1024);
        let _ = rt.with_session(|s| {
            s.cache.set_max_bytes(bytes);
            Ok(())
        });
        Ok(json!({ "limit_mb": clamped }))
    })
}

#[no_mangle]
pub extern "C" fn mystify_ios_get_proxy() -> *mut c_char {
    ffi_result(|| Ok(proxy::current()))
}

#[no_mangle]
pub extern "C" fn mystify_ios_set_proxy(proxy_json: *const c_char) -> *mut c_char {
    ffi_result(|| {
        let raw = read_cstr(proxy_json, "proxy_json")?;
        let settings: ProxySettings =
            serde_json::from_str(&raw).map_err(|e| format!("invalid proxy_json: {e}"))?;
        proxy::set(settings.clone()).map_err(|e| format!("save proxy failed: {e}"))?;
        Ok(settings)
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
    fn version_returns_v2_capabilities() {
        let v = take_json(mystify_ios_version());
        assert_eq!(v["ok"], true);
        assert_eq!(v["data"]["ios_build"], "2.0");
        assert_eq!(v["data"]["eq_bands"], 12);
        assert_eq!(v["data"]["eq_basic_bands"], 6);
        assert_eq!(v["data"]["effects"].as_array().unwrap().len(), 8);
    }

    #[test]
    fn null_pointers_return_error_envelope_without_panicking() {
        let v = take_json(mystify_ios_set_audio_quality(std::ptr::null()));
        assert_eq!(v["ok"], false);
        assert!(v["error"].as_str().unwrap().contains("null pointer"));
        mystify_ios_free_string(std::ptr::null_mut());
    }

    #[test]
    fn quality_shuffle_and_ab_parsers_work() {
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
        assert!(parse_audio_quality("invalid").is_err());

        assert_eq!(parse_shuffle_mode("balanced").unwrap(), ShuffleMode::Balanced);
        assert_eq!(parse_shuffle_mode("fresh").unwrap(), ShuffleMode::Fresh);
        assert_eq!(parse_shuffle_mode("smart").unwrap(), ShuffleMode::Smart);
        assert!(parse_shuffle_mode("chaos").is_err());

        assert_eq!(parse_ab_action("set_start").unwrap(), AbRepeatAction::SetStart);
        assert_eq!(parse_ab_action("set_end").unwrap(), AbRepeatAction::SetEnd);
        assert_eq!(parse_ab_action("clear").unwrap(), AbRepeatAction::Clear);
        assert!(parse_ab_action("nope").is_err());
    }

    #[test]
    fn eq_config_supports_pro_12_basic_6_effects_and_pitch() {
        let pro_json = serde_json::to_string(&EqConfigDto {
            enabled: true,
            gains: vec![10.0; 12],
            auto_preamp: true,
            preamp_db: 0.0,
            effect_index: 3, // Lo-Fi
            pitch_semitones: 20.0,
            pitch_current_only: true,
        })
        .unwrap();
        let cfg = parse_eq_config(&pro_json).unwrap();
        assert!(cfg.enabled);
        assert_eq!(cfg.gains, [EQ_MAX_DB; 12]);
        assert_eq!(cfg.preamp, None);
        assert_eq!(cfg.effect, EqEffect::LoFi);
        assert_eq!(cfg.pitch_semitones, PITCH_MAX_SEMITONES);
        assert!(cfg.pitch_current_only);

        let basic_json = serde_json::to_string(&EqConfigDto {
            enabled: true,
            gains: vec![3.0; 6],
            auto_preamp: false,
            preamp_db: -2.5,
            effect_index: 7, // Reverb
            pitch_semitones: -4.0,
            pitch_current_only: false,
        })
        .unwrap();
        let basic = parse_eq_config(&basic_json).unwrap();
        assert_eq!(basic.preamp, Some(-2.5));
        assert_eq!(basic.effect, EqEffect::Reverb);
        assert_eq!(basic.pitch_semitones, -4.0);

        assert!(parse_eq_config("{\"enabled\":true,\"gains\":[1,2,3]}").is_err());
    }

    #[test]
    fn snapshot_dto_includes_ab_repeat_fields() {
        let mut state = PlayerState::default();
        state.ab_repeat = AbRepeat::Active {
            start_ms: 15_000,
            end_ms: 45_000,
        };
        let dto = PlayerSnapshotDto::from_state(&state);
        assert_eq!(dto.ab_repeat_mode, "active");
        assert_eq!(dto.ab_start_ms, 15_000);
        assert_eq!(dto.ab_end_ms, 45_000);
    }

    #[test]
    fn init_device_name_and_cache_stats_work() {
        let name = CString::new("Operator iPhone").unwrap();
        let vn = take_json(mystify_ios_set_device_name(name.as_ptr()));
        assert_eq!(vn["ok"], true);
        assert_eq!(current_device_name(), "Operator iPhone");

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

        let stats = take_json(mystify_ios_cache_stats());
        assert_eq!(stats["ok"], true);
        assert_eq!(stats["data"]["file_count"], 0);

        let lim = take_json(mystify_ios_set_cache_limit_mb(1024));
        assert_eq!(lim["data"]["limit_mb"], 1024);
    }
}
