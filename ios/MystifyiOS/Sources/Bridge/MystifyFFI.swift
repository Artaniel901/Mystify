import Foundation

enum MystifyFFIError: LocalizedError {
    case nullResponse
    case invalidJSON(String)
    case rustError(String)

    var errorDescription: String? {
        switch self {
        case .nullResponse:
            return "Rust engine returned a null pointer."
        case .invalidJSON(let detail):
            return "Failed to decode engine response: \(detail)"
        case .rustError(let msg):
            return msg
        }
    }
}

private struct EmptyAck: Decodable {}

enum MystifyFFI {
    private static func decodeEnvelope<T: Decodable>(_ rawPtr: UnsafeMutablePointer<CChar>?) throws -> T {
        guard let ptr = rawPtr else {
            throw MystifyFFIError.nullResponse
        }
        defer { mystify_ios_free_string(ptr) }
        let text = String(cString: ptr)
        guard let data = text.data(using: .utf8) else {
            throw MystifyFFIError.invalidJSON("invalid UTF-8")
        }
        do {
            let env = try JSONDecoder().decode(FfiEnvelope<T>.self, from: data)
            if env.ok, let payload = env.data {
                return payload
            }
            throw MystifyFFIError.rustError(env.error ?? "Unknown engine error")
        } catch let err as MystifyFFIError {
            throw err
        } catch {
            throw MystifyFFIError.invalidJSON("\(error.localizedDescription)")
        }
    }

    private static func expectOK(_ rawPtr: UnsafeMutablePointer<CChar>?) throws {
        let _: EmptyAck = try decodeEnvelope(rawPtr)
    }

    static func registerWaker(_ callback: (@convention(c) () -> Void)?) {
        mystify_ios_register_waker(callback)
    }

    static func version() throws -> VersionInfo {
        try decodeEnvelope(mystify_ios_version())
    }

    static func initialize(
        dataDir: String,
        cacheDir: String,
        timezone: String,
        acceptLanguage: String
    ) throws -> AuthStatus {
        try dataDir.withCString { d in
            try cacheDir.withCString { c in
                try timezone.withCString { tz in
                    try acceptLanguage.withCString { lang in
                        try decodeEnvelope(mystify_ios_init(d, c, tz, lang))
                    }
                }
            }
        }
    }

    static func authStatus() throws -> AuthStatus {
        try decodeEnvelope(mystify_ios_auth_status())
    }

    static func startDeviceLogin() throws -> DeviceCodeInfo {
        try decodeEnvelope(mystify_ios_start_device_login())
    }

    static func pollDeviceLogin(deviceCode: String) throws -> DevicePollResult {
        try deviceCode.withCString { code in
            try decodeEnvelope(mystify_ios_poll_device_login(code))
        }
    }

    static func logout() throws -> AuthStatus {
        try decodeEnvelope(mystify_ios_logout())
    }

    static func loadHome(facet: String = "") throws -> HomeData {
        try facet.withCString { f in
            try decodeEnvelope(mystify_ios_load_home(f))
        }
    }

    static func loadSearch(query: String) throws -> SearchData {
        try query.withCString { q in
            try decodeEnvelope(mystify_ios_load_search(q))
        }
    }

    static func loadLibrary() throws -> LibraryV3 {
        try decodeEnvelope(mystify_ios_load_library())
    }

    static func loadLikedSongs() throws -> PlaylistPage {
        try decodeEnvelope(mystify_ios_load_liked_songs())
    }

    static func loadPlaylist(uri: String) throws -> PlaylistPage {
        try uri.withCString { u in
            try decodeEnvelope(mystify_ios_load_playlist(u))
        }
    }

    static func loadAlbum(uri: String) throws -> AlbumPage {
        try uri.withCString { u in
            try decodeEnvelope(mystify_ios_load_album(u))
        }
    }

    static func loadArtist(uri: String) throws -> ArtistPage {
        try uri.withCString { u in
            try decodeEnvelope(mystify_ios_load_artist(u))
        }
    }

    static func loadLyrics(trackURI: String) throws -> LyricsData {
        try trackURI.withCString { u in
            try decodeEnvelope(mystify_ios_load_lyrics(u))
        }
    }

    static func setTrackLiked(trackURI: String, liked: Bool) throws {
        try trackURI.withCString { u in
            try expectOK(mystify_ios_set_track_liked(u, liked))
        }
    }

    static func areTracksLiked(uris: [String]) throws -> [LikedEntry] {
        let data = try JSONEncoder().encode(uris)
        guard let json = String(data: data, encoding: .utf8) else {
            throw MystifyFFIError.invalidJSON("failed to encode track URIs")
        }
        return try json.withCString { ptr in
            try decodeEnvelope(mystify_ios_are_tracks_liked(ptr))
        }
    }

    static func playerSnapshot() throws -> PlayerSnapshot {
        try decodeEnvelope(mystify_ios_player_snapshot())
    }

    static func playContext(label: String, uri: String, tracks: [Track], startIndex: Int) throws {
        let data = try JSONEncoder().encode(tracks)
        guard let json = String(data: data, encoding: .utf8) else {
            throw MystifyFFIError.invalidJSON("failed to encode track list")
        }
        try label.withCString { l in
            try uri.withCString { u in
                try json.withCString { t in
                    try expectOK(mystify_ios_play_context(l, u, t, max(0, startIndex)))
                }
            }
        }
    }

    static func playTrack(_ track: Track) throws {
        let data = try JSONEncoder().encode(track)
        guard let json = String(data: data, encoding: .utf8) else {
            throw MystifyFFIError.invalidJSON("failed to encode track")
        }
        try json.withCString { t in
            try expectOK(mystify_ios_play_track(t))
        }
    }

    static func togglePause() throws {
        try expectOK(mystify_ios_toggle_pause())
    }

    static func setPaused(_ paused: Bool) throws {
        try expectOK(mystify_ios_set_paused(paused))
    }

    static func next() throws {
        try expectOK(mystify_ios_next())
    }

    static func previous() throws {
        try expectOK(mystify_ios_previous())
    }

    static func seek(ms: UInt64) throws {
        try expectOK(mystify_ios_seek_ms(ms))
    }

    static func setShuffle(_ enabled: Bool) throws {
        try expectOK(mystify_ios_set_shuffle(enabled))
    }

    static func cycleRepeat() throws {
        try expectOK(mystify_ios_cycle_repeat())
    }

    static func setVolume(_ volume: Float) throws {
        try expectOK(mystify_ios_set_volume(volume))
    }

    static func addToQueue(_ track: Track) throws {
        let data = try JSONEncoder().encode(track)
        guard let json = String(data: data, encoding: .utf8) else {
            throw MystifyFFIError.invalidJSON("failed to encode track")
        }
        try json.withCString { t in
            try expectOK(mystify_ios_add_to_queue(t))
        }
    }

    static func playNext(_ track: Track) throws {
        let data = try JSONEncoder().encode(track)
        guard let json = String(data: data, encoding: .utf8) else {
            throw MystifyFFIError.invalidJSON("failed to encode track")
        }
        try json.withCString { t in
            try expectOK(mystify_ios_play_next(t))
        }
    }

    static func playUpcoming(index: Int) throws {
        try expectOK(mystify_ios_play_upcoming(max(0, index)))
    }

    static func clearQueue() throws {
        try expectOK(mystify_ios_clear_queue())
    }

    static func setAudioQuality(_ option: AudioQualityOption) throws -> String {
        let res: QualityResponse = try option.rawValue.withCString { q in
            try decodeEnvelope(mystify_ios_set_audio_quality(q))
        }
        return res.quality
    }

    static func getAudioQuality() throws -> AudioQualityOption {
        let res: QualityResponse = try decodeEnvelope(mystify_ios_get_audio_quality())
        return AudioQualityOption(rawValue: res.quality) ?? .auto
    }

    static func setEqualizer(enabled: Bool, gains: [Float]) throws {
        let data = try JSONEncoder().encode(gains)
        guard let json = String(data: data, encoding: .utf8) else {
            throw MystifyFFIError.invalidJSON("failed to encode EQ gains")
        }
        try json.withCString { g in
            try expectOK(mystify_ios_set_equalizer(enabled, g))
        }
    }

    static func setCrossfade(gapless: Bool, crossfadeMs: UInt64) throws {
        try expectOK(mystify_ios_set_crossfade(gapless, crossfadeMs))
    }

    static func stop() throws {
        try expectOK(mystify_ios_stop())
    }
}
