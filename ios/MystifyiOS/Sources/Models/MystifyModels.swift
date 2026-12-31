import Foundation
import SwiftUI

struct FfiEnvelope<T: Decodable>: Decodable {
    let ok: Bool
    let data: T?
    let error: String?
}

struct VersionInfo: Decodable, Sendable {
    let version: String
    let eq_bands: Int
    let eq_max_db: Double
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
        MystifyFormat.color(from: color) ?? Color(red: 0.48, green: 0.36, blue: 0.96)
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

    enum CodingKeys: String, CodingKey {
        case now_playing, context_uri, context_label, context_len, context_index
        case shuffle
        case repeatMode = "repeat"
        case auto_advance, audio_loading, playing, paused
        case position_ms, duration_ms, playback_generation, volume
        case format_label, sample_rate, error, error_serial, queued_count, upcoming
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
        upcoming: []
    )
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
