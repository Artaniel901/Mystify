import Foundation
import SwiftUI

struct FfiEnvelope<T: Decodable>: Decodable {
    let ok: Bool
    let data: T?
    let error: String?
}

struct VersionInfo: Decodable, Sendable {
    let version: String
    let ios_build: String?
    let eq_bands: Int
    let eq_basic_bands: Int?
    let eq_max_db: Double
    let pitch_max_semitones: Double?
    let effects: [String]?
}

struct AuthStatus: Decodable, Sendable {
    let authenticated: Bool
    let username: String?
}

struct DeviceCodeInfo: Decodable, Sendable {
    let device_code: String
    let user_code: String
    let verification_uri: String
    let verification_uri_complete: String
    let expires_in: UInt64
    let interval: UInt64
}

struct DevicePollResult: Decodable, Sendable {
    let status: String
    let username: String?
}

struct ImageSource: Codable, Hashable, Sendable {
    let url: String
    let width: UInt32?
    let height: UInt32?
}

struct ImageSet: Codable, Hashable, Sendable {
    let sources: [ImageSource]

    static let empty = ImageSet(sources: [])

    func pickURL(targetWidth: UInt32 = 300) -> URL? {
        guard !sources.isEmpty else { return nil }
        let widthOf: (ImageSource) -> UInt32 = { $0.width ?? $0.height ?? 0 }
        var best: ImageSource?
        for source in sources {
            let w = widthOf(source)
            if w >= targetWidth {
                if let current = best {
                    if w < widthOf(current) {
                        best = source
                    }
                } else {
                    best = source
                }
            }
        }
        let chosen = best ?? sources.max(by: { widthOf($0) < widthOf($1) })
        guard let urlStr = chosen?.url, !urlStr.isEmpty else { return nil }
        return URL(string: urlStr)
    }
}

struct ArtistRef: Codable, Hashable, Identifiable, Sendable {
    let uri: String
    let name: String
    var id: String { uri.isEmpty ? name : uri }
}

struct AlbumRef: Codable, Hashable, Sendable {
    let uri: String
    let name: String
}

struct Track: Codable, Hashable, Identifiable, Sendable {
    let uri: String
    let title: String
    let artists: [ArtistRef]
    let artist_names: String
    let album: AlbumRef?
    let duration_ms: UInt64
    let art: ImageSet
    let color: UInt32?
    let playable: Bool
    let explicit: Bool
    let track_number: UInt32
    let disc_number: UInt32
    let playcount: UInt64?
    let added_at: String

    var id: String { uri }

    var formattedDuration: String {
        MystifyFormat.duration(ms: duration_ms)
    }

    var accentColor: Color {
        MystifyFormat.color(from: color) ?? Color(red: 0.29, green: 0.91, blue: 0.82)
    }
}

enum EntityKind: String, Codable, Hashable, Sendable {
    case album = "Album"
    case playlist = "Playlist"
    case artist = "Artist"
    case track = "Track"
    case other = "Other"

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = EntityKind(rawValue: raw) ?? .other
    }
}

struct Card: Codable, Hashable, Identifiable, Sendable {
    let uri: String
    let kind: EntityKind
    let title: String
    let subtitle: String
    let art: ImageSet
    let color: UInt32?
    let round: Bool
    let track: Track?

    var id: String { "\(kind.rawValue):\(uri):\(title)" }
}

struct HomeChip: Decodable, Hashable, Identifiable, Sendable {
    let id: String
    let label: String
}

struct HomeSection: Decodable, Hashable, Identifiable, Sendable {
    let uri: String
    let title: String
    let subtitle: String
    let cards: [Card]

    var id: String { uri.isEmpty ? title : uri }
}

struct HomeData: Decodable, Sendable {
    let greeting: String
    let chips: [HomeChip]
    let sections: [HomeSection]
}

enum TopResult: Decodable, Sendable {
    case card(Card)
    case track(Track)

    private enum CodingKeys: String, CodingKey {
        case Card
        case Track
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let card = try container.decodeIfPresent(Card.self, forKey: .Card) {
            self = .card(card)
        } else if let track = try container.decodeIfPresent(Track.self, forKey: .Track) {
            self = .track(track)
        } else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unknown TopResult variant")
            )
        }
    }
}

struct SearchData: Decodable, Sendable {
    let query: String
    let top: TopResult?
    let tracks: [Track]
    let albums: [Card]
    let artists: [Card]
    let playlists: [Card]
}

enum LibraryKind: String, Codable, Hashable, Sendable {
    case other = "Other"
    case likedSongs = "LikedSongs"
    case yourEpisodes = "YourEpisodes"
    case playlist = "Playlist"
    case artist = "Artist"
    case album = "Album"
    case show = "Show"
    case audiobook = "Audiobook"
    case episode = "Episode"
    case folder = "Folder"

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = LibraryKind(rawValue: raw) ?? .other
    }
}

struct LibraryItem: Decodable, Hashable, Identifiable, Sendable {
    let uri: String
    let kind: LibraryKind
    let name: String
    let subtitle: String
    let art: ImageSet
    let color: UInt32?
    let pinned: Bool
    let count: UInt64?
    let added_at: String
    let played_at: String
    let collaborative: Bool

    var id: String { "\(kind.rawValue):\(uri)" }
}

struct LibraryV3: Decodable, Sendable {
    let items: [LibraryItem]
    let total_count: UInt64
}

struct PlaylistPage: Decodable, Sendable {
    let uri: String
    let title: String
    let description: String
    let owner: String
    let owner_id: String
    let format: String
    let art: ImageSet
    let color: UInt32?
    let tracks: [Track]
    let total_tracks: UInt64
    let total_ms: UInt64
    let followers: UInt64
    let collaborative: Bool
}

struct AlbumPage: Decodable, Sendable {
    let uri: String
    let title: String
    let artists: [ArtistRef]
    let artist_names: String
    let art: ImageSet
    let color: UInt32?
    let tracks: [Track]
    let total_ms: UInt64
    let year: String
    let release_date: String
    let album_type: String
    let label: String
    let copyright: String
}

struct ArtistPage: Decodable, Sendable {
    let uri: String
    let name: String
    let bio: String
    let monthly_listeners: UInt64
    let followers: UInt64
    let art: ImageSet
    let header_art: ImageSet
    let color: UInt32?
    let top_tracks: [Track]
    let albums: [Card]
    let singles: [Card]
    let verified: Bool
}

struct Syllable: Decodable, Hashable, Sendable {
    let start: Int
    let start_ms: UInt64
    let end_ms: UInt64?
}

struct LyricLine: Decodable, Hashable, Identifiable, Sendable {
    let start_ms: UInt64
    let end_ms: UInt64?
    let words: String
    let syllables: [Syllable]?
    let translation: String?
    let background_words: String?
    let is_background: Bool?

    var id: String { "\(start_ms):\(words)" }
}

struct LyricsData: Decodable, Sendable {
    let sync_type: String
    let lines: [LyricLine]
    let provider: String?
    let provider_display_name: String?
    let language: String?
    let is_rtl: Bool
}

struct UpcomingItem: Decodable, Hashable, Identifiable, Sendable {
    let source: String
    let source_index: Int
    let track: Track

    var id: String { "\(source):\(source_index):\(track.uri)" }
}

struct PlayerSnapshot: Decodable, Sendable {
    let now_playing: Track?
    let context_uri: String
    let context_label: String
    let context_len: Int
    let context_index: Int
    let shuffle: Bool
    let repeatMode: String
    let auto_advance: Bool
    let audio_loading: Bool
    let playing: Bool
    let paused: Bool
    let position_ms: UInt64
    let duration_ms: UInt64
    let playback_generation: UInt64
    let volume: Float
    let format_label: String
    let sample_rate: UInt32
    let error: String?
    let error_serial: UInt64
    let queued_count: Int
    let upcoming: [UpcomingItem]
    let ab_repeat_mode: String
    let ab_start_ms: UInt64
    let ab_end_ms: UInt64
    let ab_repeat_available: Bool

    enum CodingKeys: String, CodingKey {
        case now_playing, context_uri, context_label, context_len, context_index
        case shuffle
        case repeatMode = "repeat"
        case auto_advance, audio_loading, playing, paused
        case position_ms, duration_ms, playback_generation, volume
        case format_label, sample_rate, error, error_serial, queued_count, upcoming
        case ab_repeat_mode, ab_start_ms, ab_end_ms, ab_repeat_available
    }

    var isActivelyPlaying: Bool {
        playing && !paused && now_playing != nil
    }

    static let empty = PlayerSnapshot(
        now_playing: nil,
        context_uri: "",
        context_label: "",
        context_len: 0,
        context_index: 0,
        shuffle: false,
        repeatMode: "off",
        auto_advance: true,
        audio_loading: false,
        playing: false,
        paused: false,
        position_ms: 0,
        duration_ms: 0,
        playback_generation: 0,
        volume: 1.0,
        format_label: "",
        sample_rate: 0,
        error: nil,
        error_serial: 0,
        queued_count: 0,
        upcoming: [],
        ab_repeat_mode: "off",
        ab_start_ms: 0,
        ab_end_ms: 0,
        ab_repeat_available: false
    )
}

/* ==================== Connect & Jam Models ==================== */

struct ConnectDevice: Decodable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let kind: String
    let volume: Float
    let is_active: Bool
    let is_self: Bool
    let is_offline: Bool
    let can_play: Bool
    let can_be_controlled: Bool
    let can_transfer: Bool
    let disable_volume: Bool
    let brand: String
    let model: String

    var systemImage: String {
        switch kind {
        case "computer", "chromebook": return "desktopcomputer"
        case "tablet": return "ipad"
        case "smartphone": return "iphone"
        case "speaker", "audio_dongle": return "hifispeaker.fill"
        case "tv": return "appletv.fill"
        case "automobile": return "car.fill"
        case "game_console": return "gamecontroller.fill"
        case "smartwatch": return "applewatch"
        default: return "hifispeaker"
        }
    }

    var subtitle: String {
        if is_self { return "This iPhone" }
        if is_offline { return "Offline" }
        let parts = [brand, model].map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.lowercased() != "spotify" }
        return parts.isEmpty ? kind.replacingOccurrences(of: "_", with: " ").capitalized : parts.joined(separator: " • ")
    }
}

struct RemotePlayback: Decodable, Hashable, Sendable {
    let active_device_id: String
    let active_device_name: String
    let context_uri: String
    let track_uri: String
    let title: String
    let artist: String
    let album: String
    let image_url: String
    let position_ms: UInt64
    let duration_ms: UInt64
    let is_playing: Bool
    let is_paused: Bool
    let shuffle: Bool
    let repeatMode: String
    let timestamp_ms: UInt64

    enum CodingKeys: String, CodingKey {
        case active_device_id, active_device_name, context_uri, track_uri
        case title, artist, album, image_url, position_ms, duration_ms
        case is_playing, is_paused, shuffle
        case repeatMode = "repeat"
        case timestamp_ms
    }

    var estimatedPositionMs: UInt64 {
        guard is_playing && !is_paused && timestamp_ms > 0 else { return position_ms }
        let nowMs = UInt64(Date().timeIntervalSince1970 * 1000.0)
        let delta = nowMs > timestamp_ms ? nowMs - timestamp_ms : 0
        if delta < 300_000 {
            return min(duration_ms, position_ms + delta)
        }
        return position_ms
    }
}

struct ConnectSnapshot: Decodable, Sendable {
    let local_id: String
    let device_name: String
    let connection_id: String
    let connected: Bool
    let status: String
    let active_device_id: String
    let active_is_remote: Bool
    let devices: [ConnectDevice]
    let remote_playback: RemotePlayback?
    let revision: UInt64
    let error: String?

    static let empty = ConnectSnapshot(
        local_id: "",
        device_name: "iPhone",
        connection_id: "",
        connected: false,
        status: "Connecting...",
        active_device_id: "",
        active_is_remote: false,
        devices: [],
        remote_playback: nil,
        revision: 0,
        error: nil
    )
}

struct JamMember: Decodable, Hashable, Identifiable, Sendable {
    let id: String
    let username: String
    let display_name: String?
    let image_url: String?
    let large_image_url: String?
    let is_listening: Bool?
    let is_controlling: Bool?

    var effectiveName: String {
        if let d = display_name, !d.isEmpty { return d }
        if !username.isEmpty { return username }
        return id
    }
}

struct JamSession: Decodable, Sendable {
    let session_id: String
    let join_session_token: String?
    let join_session_url: String?
    let session_owner_id: String
    let session_members: [JamMember]
    let is_session_owner: Bool
    let queue_only_mode: Bool
    let is_listening: Bool
    let is_controlling: Bool
}

struct JamState: Decodable, Sendable {
    let active: Bool
    let session: JamSession?
    let invite_url: String?
    let is_host: Bool
    let member_count: Int
    let last_reason: String?

    static let empty = JamState(
        active: false,
        session: nil,
        invite_url: nil,
        is_host: false,
        member_count: 0,
        last_reason: nil
    )
}

struct JamPreview: Decodable, Sendable {
    let token: String
    let session: JamSession
}

struct JamJoinResponse: Decodable, Sendable {
    let state: JamState
    let fell_back_to_control: Bool
}

/* ==================== Discovery, DSP, Cache & Proxy ==================== */

struct FriendActivity: Decodable, Hashable, Identifiable, Sendable {
    let user_name: String
    let user_uri: String
    let user_image: String
    let track_name: String
    let track_uri: String
    let artist_name: String
    let album_name: String
    let album_image: String
    let context_name: String
    let context_uri: String
    let timestamp_ms: UInt64
    let playing: Bool
    let age_label: String

    var id: String { "\(user_uri):\(track_uri):\(timestamp_ms)" }
}

struct EqConfigPayload: Encodable, Sendable {
    let enabled: Bool
    let gains: [Float]
    let auto_preamp: Bool
    let preamp_db: Float
    let effect_index: Int
    let pitch_semitones: Float
    let pitch_current_only: Bool
}

struct EqApplyResponse: Decodable, Sendable {
    let enabled: Bool
    let preamp_db: Float
    let effect: String
    let pitch_semitones: Float
}

struct PlaybackOptionsPayload: Encodable, Sendable {
    let smart_crossfade: Bool?
    let manual_crossfade: Bool?
    let keep_queue: Bool?
    let pause_on_disconnect: Bool?
    let auto_advance: Bool?
}

struct CacheStats: Decodable, Sendable {
    let audio_bytes: UInt64
    let max_bytes: UInt64
    let file_count: Int

    static let empty = CacheStats(audio_bytes: 0, max_bytes: 512 * 1024 * 1024, file_count: 0)

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(audio_bytes), countStyle: .file)
    }
}

struct ProxySettingsModel: Codable, Equatable, Sendable {
    var mode: String
    var host: String
    var port: UInt16
    var username: String
    var password: String

    static let `default` = ProxySettingsModel(mode: "auto", host: "", port: 8080, username: "", password: "")
}

struct LikedEntry: Decodable, Sendable {
    let uri: String
    let liked: Bool
}

struct QualityResponse: Decodable, Sendable {
    let quality: String
}

enum AudioQualityOption: String, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case lossless = "lossless"
    case veryHigh = "very_high"
    case high = "high"
    case normal = "normal"
    case low = "low"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "Auto (Highest Available)"
        case .lossless: return "Lossless (FLAC)"
        case .veryHigh: return "Very High (320 kbps)"
        case .high: return "High (160 kbps)"
        case .normal: return "Normal (96 kbps)"
        case .low: return "Low (Data Saver)"
        }
    }
}

enum LoudnessOption: String, CaseIterable, Identifiable, Sendable {
    case off = "off"
    case quiet = "quiet"
    case normal = "normal"
    case loud = "loud"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "Off (Original Dynamics)"
        case .quiet: return "Quiet (-18 LUFS)"
        case .normal: return "Normal (-14 LUFS)"
        case .loud: return "Loud (-11 LUFS)"
        }
    }

    var lufsValue: Float? {
        switch self {
        case .off: return nil
        case .quiet: return -18.0
        case .normal: return -14.0
        case .loud: return -11.0
        }
    }
}

enum ShuffleModeOption: String, CaseIterable, Identifiable, Sendable {
    case random = "random"
    case balanced = "balanced"
    case fresh = "fresh"
    case smart = "smart"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .random: return "Random"
        case .balanced: return "Balanced (Spread Artists)"
        case .fresh: return "Fresh (Less Recently Played)"
        case .smart: return "Smart Shuffle"
        }
    }
}

enum EqSoundEffect: Int, CaseIterable, Identifiable, Sendable {
    case none = 0
    case underwater = 1
    case underwaterWave = 2
    case lofi = 3
    case telephone = 4
    case echo = 5
    case chorus = 6
    case reverb = 7

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .none: return "None"
        case .underwater: return "Underwater"
        case .underwaterWave: return "Underwater Wave"
        case .lofi: return "Lo-Fi"
        case .telephone: return "Telephone"
        case .echo: return "Echo"
        case .chorus: return "Chorus"
        case .reverb: return "Reverb"
        }
    }

    var icon: String {
        switch self {
        case .none: return "waveform"
        case .underwater: return "drop.fill"
        case .underwaterWave: return "water.waves"
        case .lofi: return "radio.fill"
        case .telephone: return "phone.fill"
        case .echo: return "dot.radiowaves.right"
        case .chorus: return "sparkles"
        case .reverb: return "building.columns.fill"
        }
    }
}

enum SleepTimerOption: String, CaseIterable, Identifiable, Sendable {
    case off = "off"
    case min5 = "5m"
    case min15 = "15m"
    case min30 = "30m"
    case min60 = "60m"
    case endOfTrack = "end"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "Off"
        case .min5: return "5 Minutes"
        case .min15: return "15 Minutes"
        case .min30: return "30 Minutes"
        case .min60: return "60 Minutes"
        case .endOfTrack: return "End of Current Track"
        }
    }

    var seconds: Int? {
        switch self {
        case .min5: return 5 * 60
        case .min15: return 15 * 60
        case .min30: return 30 * 60
        case .min60: return 60 * 60
        case .off, .endOfTrack: return nil
        }
    }
}

enum CollectionTarget: Hashable {
    case likedSongs
    case playlist(uri: String, title: String)
    case album(uri: String, title: String)
    case artist(uri: String, name: String)
}

enum MystifyFormat {
    static func duration(ms: UInt64) -> String {
        let totalSeconds = Int(ms / 1000)
        let mins = totalSeconds / 60
        let secs = totalSeconds % 60
        return String(format: "%d:%02d", mins, secs)
    }

    static func color(from rgb: UInt32?) -> Color? {
        guard let rgb else { return nil }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}
