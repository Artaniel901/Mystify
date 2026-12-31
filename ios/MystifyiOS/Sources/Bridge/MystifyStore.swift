import Foundation
import SwiftUI

private weak var globalMystifyStore: MystifyStore?

private let rustPlayerWaker: @convention(c) () -> Void = {
    DispatchQueue.main.async {
        globalMystifyStore?.refreshSnapshotNow()
    }
}

@MainActor
final class MystifyStore: ObservableObject {
    @Published var isInitialized = false
    @Published var isAuthenticated = false
    @Published var username: String?
    @Published var engineVersion = "0.10.0"

    @Published var deviceCode: DeviceCodeInfo?
    @Published var authMessage: String?
    @Published var isPollingLogin = false

    @Published var homeData: HomeData?
    @Published var selectedHomeFacet = ""
    @Published var isLoadingHome = false

    @Published var libraryData: LibraryV3?
    @Published var isLoadingLibrary = false

    @Published var searchQuery = ""
    @Published var searchData: SearchData?
    @Published var isSearching = false

    @Published var snapshot: PlayerSnapshot = .empty
    @Published var currentLyrics: LyricsData?
    @Published var lyricsTrackURI: String?
    @Published var isLoadingLyrics = false
    @Published var likedMap: [String: Bool] = [:]

    @Published var audioQuality: AudioQualityOption = .auto
    @Published var eqEnabled = false
    @Published var eqGains: [Float] = Array(repeating: 0.0, count: 12)
    @Published var gaplessEnabled = true
    @Published var crossfadeSeconds: Double = 0.0

    @Published var bannerError: String?

    private var playheadTimer: Timer?
    private var loginPollTask: Task<Void, Never>?
    private var lastLoadedTrackURI: String?

    init() {
        globalMystifyStore = self
        configureSystemIntegrations()
    }

    private func configureSystemIntegrations() {
        AudioSessionManager.shared.onShouldPause = { [weak self] in
            Task { @MainActor in self?.setPaused(true) }
        }
        AudioSessionManager.shared.onShouldResume = { [weak self] in
            Task { @MainActor in self?.setPaused(false) }
        }
        let np = NowPlayingManager.shared
        np.onPlay = { [weak self] in self?.setPaused(false) }
        np.onPause = { [weak self] in self?.setPaused(true) }
        np.onTogglePause = { [weak self] in self?.togglePause() }
        np.onNext = { [weak self] in self?.nextTrack() }
        np.onPrevious = { [weak self] in self?.previousTrack() }
        np.onSeek = { [weak self] ms in self?.seek(ms: ms) }
        np.registerRemoteCommands()
    }

    func bootstrap() async {
        guard !isInitialized else { return }

        let fm = FileManager.default
        let appSupport = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        let caches = (try? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory

        var dataURL = appSupport.appendingPathComponent("mystify", isDirectory: true)
        var cacheURL = caches.appendingPathComponent("mystify", isDirectory: true)
        try? fm.createDirectory(at: dataURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: cacheURL, withIntermediateDirectories: true)

        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? cacheURL.setResourceValues(values)
        try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: dataURL.path)

        let tz = TimeZone.current.identifier
        let lang = Locale.preferredLanguages.prefix(2).joined(separator: ",")

        MystifyFFI.registerWaker(rustPlayerWaker)

        do {
            let status: AuthStatus = try await runBlocking {
                try MystifyFFI.initialize(
                    dataDir: dataURL.path,
                    cacheDir: cacheURL.path,
                    timezone: tz,
                    acceptLanguage: lang
                )
            }
            if let ver = try? await runBlocking({ try MystifyFFI.version() }) {
                engineVersion = ver.version
            }
            if let q = try? await runBlocking({ try MystifyFFI.getAudioQuality() }) {
                audioQuality = q
            }
            isAuthenticated = status.authenticated
            username = status.username
            isInitialized = true
            startPlayheadTimer()
            if isAuthenticated {
                refreshSnapshotNow()
                await loadInitialCatalog()
            }
        } catch {
            bannerError = error.localizedDescription
            isInitialized = true
        }
    }

    func startDeviceLogin() async {
        bannerError = nil
        authMessage = "Requesting Spotify device code..."
        loginPollTask?.cancel()
        do {
            let code = try await runBlocking { try MystifyFFI.startDeviceLogin() }
            deviceCode = code
            authMessage = "Approve code \(code.user_code) in Spotify to finish signing in."
            beginPolling(code: code)
        } catch {
            authMessage = nil
            bannerError = error.localizedDescription
        }
    }

    private func beginPolling(code: DeviceCodeInfo) {
        loginPollTask?.cancel()
        isPollingLogin = true
        let deviceCodeStr = code.device_code
        var intervalSec = max(UInt64(3), code.interval)

        loginPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalSec * 1_000_000_000)
                if Task.isCancelled { break }
                do {
                    let result = try await runBlocking {
                        try MystifyFFI.pollDeviceLogin(deviceCode: deviceCodeStr)
                    }
                    guard let self else { return }
                    switch result.status {
                    case "authorized":
                        self.isPollingLogin = false
                        self.isAuthenticated = true
                        self.username = result.username
                        self.deviceCode = nil
                        self.authMessage = nil
                        self.refreshSnapshotNow()
                        await self.loadInitialCatalog()
                        return
                    case "slow_down":
                        intervalSec += 5
                    case "expired":
                        self.isPollingLogin = false
                        self.authMessage = "Login code expired. Tap Sign in again."
                        return
                    case "denied":
                        self.isPollingLogin = false
                        self.authMessage = "Authorization was denied."
                        return
                    default:
                        break
                    }
                } catch {
                    guard let self else { return }
                    self.authMessage = "Waiting for approval... (\(error.localizedDescription))"
                }
            }
        }
    }

    func cancelLogin() {
        loginPollTask?.cancel()
        isPollingLogin = false
        deviceCode = nil
        authMessage = nil
    }

    func logout() async {
        loginPollTask?.cancel()
        do {
            _ = try await runBlocking { try MystifyFFI.logout() }
            isAuthenticated = false
            username = nil
            homeData = nil
            libraryData = nil
            searchData = nil
            snapshot = .empty
            currentLyrics = nil
            NowPlayingManager.shared.update(snapshot: .empty)
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func loadInitialCatalog() async {
        async let home: Void = loadHome(facet: selectedHomeFacet)
        async let lib: Void = loadLibrary()
        _ = await (home, lib)
    }

    func loadHome(facet: String = "") async {
        selectedHomeFacet = facet
        isLoadingHome = true
        defer { isLoadingHome = false }
        do {
            homeData = try await runBlocking { try MystifyFFI.loadHome(facet: facet) }
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func loadLibrary() async {
        isLoadingLibrary = true
        defer { isLoadingLibrary = false }
        do {
            libraryData = try await runBlocking { try MystifyFFI.loadLibrary() }
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func runSearch() async {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchData = nil
            return
        }
        isSearching = true
        defer { isSearching = false }
        do {
            searchData = try await runBlocking { try MystifyFFI.loadSearch(query: q) }
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func fetchPlaylist(uri: String) async throws -> PlaylistPage {
        try await runBlocking { try MystifyFFI.loadPlaylist(uri: uri) }
    }

    func fetchLikedSongs() async throws -> PlaylistPage {
        try await runBlocking { try MystifyFFI.loadLikedSongs() }
    }

    func fetchAlbum(uri: String) async throws -> AlbumPage {
        try await runBlocking { try MystifyFFI.loadAlbum(uri: uri) }
    }

    func fetchArtist(uri: String) async throws -> ArtistPage {
        try await runBlocking { try MystifyFFI.loadArtist(uri: uri) }
    }

    func playContext(label: String, uri: String, tracks: [Track], startIndex: Int = 0) {
        AudioSessionManager.shared.configureAndActivate()
        Task {
            do {
                try await runBlocking {
                    try MystifyFFI.playContext(label: label, uri: uri, tracks: tracks, startIndex: startIndex)
                }
                refreshSnapshotNow()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func playTrack(_ track: Track) {
        AudioSessionManager.shared.configureAndActivate()
        Task {
            do {
                try await runBlocking { try MystifyFFI.playTrack(track) }
                refreshSnapshotNow()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func togglePause() {
        AudioSessionManager.shared.configureAndActivate()
        Task {
            do {
                try await runBlocking { try MystifyFFI.togglePause() }
                refreshSnapshotNow()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func setPaused(_ paused: Bool) {
        if !paused {
            AudioSessionManager.shared.configureAndActivate()
        }
        Task {
            do {
                try await runBlocking { try MystifyFFI.setPaused(paused) }
                refreshSnapshotNow()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func nextTrack() {
        Task {
            do {
                try await runBlocking { try MystifyFFI.next() }
                refreshSnapshotNow()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func previousTrack() {
        Task {
            do {
                try await runBlocking { try MystifyFFI.previous() }
                refreshSnapshotNow()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func seek(ms: UInt64) {
        Task {
            do {
                try await runBlocking { try MystifyFFI.seek(ms: ms) }
                refreshSnapshotNow()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func toggleShuffle() {
        let nextValue = !snapshot.shuffle
        Task {
            do {
                try await runBlocking { try MystifyFFI.setShuffle(nextValue) }
                refreshSnapshotNow()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func cycleRepeat() {
        Task {
            do {
                try await runBlocking { try MystifyFFI.cycleRepeat() }
                refreshSnapshotNow()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func addToQueue(_ track: Track) {
        Task {
            do {
                try await runBlocking { try MystifyFFI.addToQueue(track) }
                refreshSnapshotNow()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func playNext(_ track: Track) {
        Task {
            do {
                try await runBlocking { try MystifyFFI.playNext(track) }
                refreshSnapshotNow()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func playUpcoming(index: Int) {
        AudioSessionManager.shared.configureAndActivate()
        Task {
            do {
                try await runBlocking { try MystifyFFI.playUpcoming(index: index) }
                refreshSnapshotNow()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func clearQueue() {
        Task {
            do {
                try await runBlocking { try MystifyFFI.clearQueue() }
                refreshSnapshotNow()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func toggleLike(trackURI: String) {
        let target = !(likedMap[trackURI] ?? false)
        likedMap[trackURI] = target
        Task {
            do {
                try await runBlocking {
                    try MystifyFFI.setTrackLiked(trackURI: trackURI, liked: target)
                }
            } catch {
                likedMap[trackURI] = !target
                bannerError = error.localizedDescription
            }
        }
    }

    func checkLikedStatus(for uris: [String]) {
        let missing = uris.filter { likedMap[$0] == nil }
        guard !missing.isEmpty else { return }
        Task {
            if let rows = try? await runBlocking({ try MystifyFFI.areTracksLiked(uris: missing) }) {
                for row in rows {
                    likedMap[row.uri] = row.liked
                }
            }
        }
    }

    func updateAudioQuality(_ option: AudioQualityOption) {
        audioQuality = option
        Task {
            do {
                _ = try await runBlocking { try MystifyFFI.setAudioQuality(option) }
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func applyEqualizer() {
        let enabled = eqEnabled
        let gains = eqGains
        Task {
            do {
                try await runBlocking { try MystifyFFI.setEqualizer(enabled: enabled, gains: gains) }
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func applyTransitions() {
        let gapless = gaplessEnabled
        let ms = UInt64(max(0, crossfadeSeconds * 1000.0))
        Task {
            do {
                try await runBlocking { try MystifyFFI.setCrossfade(gapless: gapless, crossfadeMs: ms) }
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func loadLyricsForCurrentTrack() async {
        guard let uri = snapshot.now_playing?.uri, !uri.isEmpty else {
            currentLyrics = nil
            lyricsTrackURI = nil
            return
        }
        if lyricsTrackURI == uri && currentLyrics != nil { return }
        isLoadingLyrics = true
        lyricsTrackURI = uri
        defer { isLoadingLyrics = false }
        do {
            let loaded = try await runBlocking { try MystifyFFI.loadLyrics(trackURI: uri) }
            if lyricsTrackURI == uri {
                currentLyrics = loaded
            }
        } catch {
            if lyricsTrackURI == uri {
                currentLyrics = nil
            }
        }
    }

    func refreshSnapshotNow() {
        guard isAuthenticated else { return }
        Task.detached(priority: .userInitiated) {
            guard let snap = try? MystifyFFI.playerSnapshot() else { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.snapshot = snap
                NowPlayingManager.shared.update(snapshot: snap)
                if let uri = snap.now_playing?.uri, uri != self.lastLoadedTrackURI {
                    self.lastLoadedTrackURI = uri
                    self.currentLyrics = nil
                    self.lyricsTrackURI = nil
                    self.checkLikedStatus(for: [uri])
                }
            }
        }
    }

    private func startPlayheadTimer() {
        playheadTimer?.invalidate()
        playheadTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isAuthenticated else { return }
                if self.snapshot.isActivelyPlaying || self.snapshot.audio_loading {
                    self.refreshSnapshotNow()
                }
            }
        }
    }

    private func runBlocking<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
