import Foundation
import SwiftUI
import UIKit

private weak var globalMystifyStore: MystifyStore?

private let rustPlayerWaker: @convention(c) () -> Void = {
    DispatchQueue.main.async {
        globalMystifyStore?.refreshAllLiveState()
    }
}

@MainActor
final class MystifyStore: ObservableObject {
    @Published var isInitialized = false
    @Published var isAuthenticated = false
    @Published var username: String?
    @Published var engineVersion = "0.10.0"
    @Published var deviceName: String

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

    @Published var whatsNewCards: [Card] = []
    @Published var isLoadingWhatsNew = false
    @Published var friendsActivity: [FriendActivity] = []
    @Published var isLoadingFriends = false

    @Published var snapshot: PlayerSnapshot = .empty
    @Published var connect: ConnectSnapshot = .empty
    @Published var jam: JamState = .empty
    @Published var isJamBusy = false
    @Published var jamPreview: JamPreview?

    @Published var currentLyrics: LyricsData?
    @Published var lyricsTrackURI: String?
    @Published var isLoadingLyrics = false
    @Published var lyricOffsetMs: Int = 0
    @Published var likedMap: [String: Bool] = [:]

    /* Audio, DSP & Playback Preferences */
    @Published var audioQuality: AudioQualityOption = .auto
    @Published var loudnessOption: LoudnessOption = .normal
    @Published var shuffleMode: ShuffleModeOption = .random

    @Published var eqEnabled = false
    @Published var eqProMode = true
    @Published var eqGains: [Float] = Array(repeating: 0.0, count: 12)
    @Published var eqAutoPreamp = true
    @Published var eqPreampDb: Float = 0.0
    @Published var eqMeasuredPreampDb: Float = 0.0
    @Published var eqEffect: EqSoundEffect = .none
    @Published var pitchSemitones: Float = 0.0
    @Published var pitchCurrentOnly = false

    @Published var gaplessEnabled = true
    @Published var smartCrossfade = true
    @Published var manualCrossfade = false
    @Published var crossfadeSeconds: Double = 0.0
    @Published var keepQueue = false
    @Published var pauseOnDisconnect = true
    @Published var autoAdvance = true

    @Published var sleepTimer: SleepTimerOption = .off
    @Published var sleepSecondsRemaining: Int = 0

    /* Storage & Proxy */
    @Published var cacheStats: CacheStats = .empty
    @Published var cacheLimitMB: UInt64 = 512
    @Published var proxySettings: ProxySettingsModel = .default

    @Published var bannerError: String?
    @Published var toastMessage: String?

    private var playheadTimer: Timer?
    private var sleepCountdownTimer: Timer?
    private var loginPollTask: Task<Void, Never>?
    private var lastLoadedTrackURI: String?

    init() {
        let d = UserDefaults.standard
        self.deviceName = d.string(forKey: "mystify.deviceName") ?? UIDevice.current.name
        self.audioQuality = AudioQualityOption(rawValue: d.string(forKey: "mystify.audioQuality") ?? "") ?? .auto
        self.loudnessOption = LoudnessOption(rawValue: d.string(forKey: "mystify.loudness") ?? "") ?? .normal
        self.shuffleMode = ShuffleModeOption(rawValue: d.string(forKey: "mystify.shuffleMode") ?? "") ?? .random
        self.eqEnabled = d.bool(forKey: "mystify.eqEnabled")
        self.eqProMode = d.object(forKey: "mystify.eqProMode") as? Bool ?? true
        if let savedGains = d.array(forKey: "mystify.eqGains") as? [Double], savedGains.count == 12 {
            self.eqGains = savedGains.map { Float($0) }
        }
        self.eqAutoPreamp = d.object(forKey: "mystify.eqAutoPreamp") as? Bool ?? true
        self.eqPreampDb = d.float(forKey: "mystify.eqPreampDb")
        self.eqEffect = EqSoundEffect(rawValue: d.integer(forKey: "mystify.eqEffect")) ?? .none
        self.pitchSemitones = d.float(forKey: "mystify.pitchSemitones")
        self.pitchCurrentOnly = d.bool(forKey: "mystify.pitchCurrentOnly")
        self.gaplessEnabled = d.object(forKey: "mystify.gapless") as? Bool ?? true
        self.smartCrossfade = d.object(forKey: "mystify.smartCrossfade") as? Bool ?? true
        self.manualCrossfade = d.bool(forKey: "mystify.manualCrossfade")
        self.crossfadeSeconds = d.double(forKey: "mystify.crossfadeSeconds")
        self.keepQueue = d.bool(forKey: "mystify.keepQueue")
        self.pauseOnDisconnect = d.object(forKey: "mystify.pauseOnDisconnect") as? Bool ?? true
        self.autoAdvance = d.object(forKey: "mystify.autoAdvance") as? Bool ?? true
        let savedCache = UInt64(d.integer(forKey: "mystify.cacheLimitMB"))
        self.cacheLimitMB = savedCache >= 64 ? savedCache : 512

        globalMystifyStore = self
        configureSystemIntegrations()
    }

    var isControllingRemote: Bool {
        connect.active_is_remote && connect.remote_playback != nil
    }

    private func configureSystemIntegrations() {
        AudioSessionManager.shared.onShouldPause = { [weak self] in
            Task { @MainActor in
                guard let self, self.pauseOnDisconnect else { return }
                self.setPaused(true)
            }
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

    func showToast(_ message: String) {
        toastMessage = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if self?.toastMessage == message {
                self?.toastMessage = nil
            }
        }
    }

    func bootstrap() async {
        guard !isInitialized else { return }

        let fm = FileManager.default
        let appSupport = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        let caches = (try? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory

        let dataURL = appSupport.appendingPathComponent("mystify", isDirectory: true)
        var cacheURL = caches.appendingPathComponent("mystify", isDirectory: true)
        try? fm.createDirectory(at: dataURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: cacheURL, withIntermediateDirectories: true)

        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? cacheURL.setResourceValues(values)
        try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: dataURL.path)

        let tz = TimeZone.current.identifier
        let lang = Locale.preferredLanguages.prefix(2).joined(separator: ",")
        let devName = deviceName

        MystifyFFI.registerWaker(rustPlayerWaker)

        do {
            let status: AuthStatus = try await runBlocking {
                try? MystifyFFI.setDeviceName(devName)
                return try MystifyFFI.initialize(
                    dataDir: dataURL.path,
                    cacheDir: cacheURL.path,
                    timezone: tz,
                    acceptLanguage: lang
                )
            }
            if let ver = try? await runBlocking({ try MystifyFFI.version() }) {
                engineVersion = "\(ver.version)\(ver.ios_build.map { " (iOS v\($0))" } ?? "")"
            }
            if let proxy = try? await runBlocking({ try MystifyFFI.getProxy() }) {
                proxySettings = proxy
            }
            isAuthenticated = status.authenticated
            username = status.username
            isInitialized = true
            startPlayheadTimer()
            if isAuthenticated {
                applyAllSavedAudioPreferences()
                refreshAllLiveState()
                await loadInitialCatalog()
                await refreshCacheStats()
            }
        } catch {
            bannerError = error.localizedDescription
            isInitialized = true
        }
    }

    private func applyAllSavedAudioPreferences() {
        updateAudioQuality(audioQuality)
        applyLoudness()
        applyEqualizer()
        applyTransitions()
        applyShuffleMode()
        applyPlaybackOptions()
        updateCacheLimit(mb: cacheLimitMB)
    }

    /* ==================== Auth ==================== */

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
                        self.applyAllSavedAudioPreferences()
                        self.refreshAllLiveState()
                        await self.loadInitialCatalog()
                        await self.refreshCacheStats()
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
            connect = .empty
            jam = .empty
            currentLyrics = nil
            NowPlayingManager.shared.update(snapshot: .empty)
        } catch {
            bannerError = error.localizedDescription
        }
    }

    /* ==================== Catalog & Discovery ==================== */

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

    func loadWhatsNew() async {
        isLoadingWhatsNew = true
        defer { isLoadingWhatsNew = false }
        do {
            whatsNewCards = try await runBlocking { try MystifyFFI.loadWhatsNew() }
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func loadFriends() async {
        isLoadingFriends = true
        defer { isLoadingFriends = false }
        do {
            friendsActivity = try await runBlocking { try MystifyFFI.loadFriends() }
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

    /* ==================== Spotify Connect & Jam ==================== */

    func refreshConnectDevices() {
        Task {
            do {
                try await runBlocking { try MystifyFFI.connectRefresh() }
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func transferPlayback(to device: ConnectDevice, paused: Bool = false) {
        if device.is_self {
            AudioSessionManager.shared.configureAndActivate()
        }
        Task {
            do {
                try await runBlocking {
                    try MystifyFFI.connectTransfer(targetDeviceId: device.id, paused: paused)
                }
                showToast("Switching to \(device.name)...")
                try? await Task.sleep(nanoseconds: 500_000_000)
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func transferToThisPhone() {
        guard !connect.local_id.isEmpty else { return }
        AudioSessionManager.shared.configureAndActivate()
        let localId = connect.local_id
        Task {
            do {
                try await runBlocking {
                    try MystifyFFI.connectTransfer(targetDeviceId: localId, paused: false)
                }
                showToast("Switched playback to \(deviceName)")
                try? await Task.sleep(nanoseconds: 500_000_000)
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func setRemoteVolume(deviceId: String, percent: Int) {
        Task {
            do {
                try await runBlocking {
                    try MystifyFFI.connectRemoteCommand(action: "volume", argStr: deviceId, argNum: Int64(percent))
                }
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func refreshJam() async {
        isJamBusy = true
        defer { isJamBusy = false }
        do {
            jam = try await runBlocking { try MystifyFFI.jamRefresh() }
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func startJam() async {
        isJamBusy = true
        defer { isJamBusy = false }
        do {
            jam = try await runBlocking { try MystifyFFI.jamStart() }
            showToast("Spotify Jam started!")
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func previewJam(input: String) async {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isJamBusy = true
        jamPreview = nil
        defer { isJamBusy = false }
        do {
            jamPreview = try await runBlocking { try MystifyFFI.jamPreview(input: trimmed) }
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func joinJam(token: String, listenOnThisDevice: Bool) async {
        isJamBusy = true
        defer { isJamBusy = false }
        let mode = listenOnThisDevice ? "listen_and_control" : "control_only"
        if listenOnThisDevice {
            AudioSessionManager.shared.configureAndActivate()
        }
        do {
            let res = try await runBlocking { try MystifyFFI.jamJoin(token: token, mode: mode) }
            jam = res.state
            jamPreview = nil
            if res.fell_back_to_control {
                showToast("Joined Jam (Host's speaker mode)")
            } else {
                showToast("Joined Spotify Jam!")
            }
            refreshConnectDevices()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func leaveJam() async {
        isJamBusy = true
        defer { isJamBusy = false }
        do {
            jam = try await runBlocking { try MystifyFFI.jamLeave() }
            showToast("Left Jam")
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func endJam() async {
        isJamBusy = true
        defer { isJamBusy = false }
        do {
            jam = try await runBlocking { try MystifyFFI.jamEnd() }
            showToast("Jam ended")
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func kickJamMember(memberId: String) async {
        do {
            try await runBlocking { try MystifyFFI.jamKick(memberId: memberId) }
            await refreshJam()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func setJamQueueOnly(_ queueOnly: Bool) async {
        do {
            try await runBlocking { try MystifyFFI.jamSetQueueOnly(queueOnly) }
            await refreshJam()
        } catch {
            bannerError = error.localizedDescription
        }
    }

    /* ==================== Playback (Local + Remote Connect Aware) ==================== */

    func playContext(label: String, uri: String, tracks: [Track], startIndex: Int = 0) {
        if isControllingRemote, let first = tracks[safe: startIndex] {
            let target = connect.active_device_id
            Task {
                do {
                    try await runBlocking {
                        try MystifyFFI.connectRemotePlay(targetDeviceId: target, contextURI: uri, trackURI: first.uri)
                    }
                    refreshAllLiveState()
                } catch {
                    bannerError = error.localizedDescription
                }
            }
            return
        }
        AudioSessionManager.shared.configureAndActivate()
        Task {
            do {
                try await runBlocking {
                    try MystifyFFI.playContext(label: label, uri: uri, tracks: tracks, startIndex: startIndex)
                }
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func playTrack(_ track: Track) {
        if isControllingRemote {
            let target = connect.active_device_id
            Task {
                do {
                    try await runBlocking {
                        try MystifyFFI.connectRemotePlay(targetDeviceId: target, contextURI: track.album?.uri ?? "", trackURI: track.uri)
                    }
                    refreshAllLiveState()
                } catch {
                    bannerError = error.localizedDescription
                }
            }
            return
        }
        AudioSessionManager.shared.configureAndActivate()
        Task {
            do {
                try await runBlocking { try MystifyFFI.playTrack(track) }
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func togglePause() {
        if isControllingRemote, let rem = connect.remote_playback {
            let action = rem.is_playing ? "pause" : "resume"
            Task {
                do {
                    try await runBlocking { try MystifyFFI.connectRemoteCommand(action: action) }
                    refreshAllLiveState()
                } catch {
                    bannerError = error.localizedDescription
                }
            }
            return
        }
        AudioSessionManager.shared.configureAndActivate()
        Task {
            do {
                try await runBlocking { try MystifyFFI.togglePause() }
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func setPaused(_ paused: Bool) {
        if isControllingRemote {
            Task {
                do {
                    try await runBlocking { try MystifyFFI.connectRemoteCommand(action: paused ? "pause" : "resume") }
                    refreshAllLiveState()
                } catch {
                    bannerError = error.localizedDescription
                }
            }
            return
        }
        if !paused {
            AudioSessionManager.shared.configureAndActivate()
        }
        Task {
            do {
                try await runBlocking { try MystifyFFI.setPaused(paused) }
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func nextTrack() {
        if isControllingRemote {
            Task {
                do {
                    try await runBlocking { try MystifyFFI.connectRemoteCommand(action: "next") }
                    refreshAllLiveState()
                } catch {
                    bannerError = error.localizedDescription
                }
            }
            return
        }
        Task {
            do {
                try await runBlocking { try MystifyFFI.next() }
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func previousTrack() {
        if isControllingRemote {
            Task {
                do {
                    try await runBlocking { try MystifyFFI.connectRemoteCommand(action: "previous") }
                    refreshAllLiveState()
                } catch {
                    bannerError = error.localizedDescription
                }
            }
            return
        }
        Task {
            do {
                try await runBlocking { try MystifyFFI.previous() }
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func seek(ms: UInt64) {
        if isControllingRemote {
            Task {
                do {
                    try await runBlocking { try MystifyFFI.connectRemoteCommand(action: "seek", argNum: Int64(ms)) }
                    refreshAllLiveState()
                } catch {
                    bannerError = error.localizedDescription
                }
            }
            return
        }
        Task {
            do {
                try await runBlocking { try MystifyFFI.seek(ms: ms) }
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func toggleShuffle() {
        if isControllingRemote, let rem = connect.remote_playback {
            let nextVal: Int64 = rem.shuffle ? 0 : 1
            Task {
                do {
                    try await runBlocking { try MystifyFFI.connectRemoteCommand(action: "shuffle", argNum: nextVal) }
                    refreshAllLiveState()
                } catch {
                    bannerError = error.localizedDescription
                }
            }
            return
        }
        let nextValue = !snapshot.shuffle
        Task {
            do {
                try await runBlocking { try MystifyFFI.setShuffle(nextValue) }
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func cycleRepeat() {
        if isControllingRemote, let rem = connect.remote_playback {
            let nextMode: String = {
                switch rem.repeatMode {
                case "off": return "context"
                case "context": return "track"
                default: return "off"
                }
            }()
            Task {
                do {
                    try await runBlocking { try MystifyFFI.connectRemoteCommand(action: "repeat", argStr: nextMode) }
                    refreshAllLiveState()
                } catch {
                    bannerError = error.localizedDescription
                }
            }
            return
        }
        Task {
            do {
                try await runBlocking { try MystifyFFI.cycleRepeat() }
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func addToQueue(_ track: Track) {
        if isControllingRemote {
            Task {
                do {
                    try await runBlocking { try MystifyFFI.connectRemoteCommand(action: "queue", argStr: track.uri) }
                    showToast("Added to remote queue")
                } catch {
                    bannerError = error.localizedDescription
                }
            }
            return
        }
        Task {
            do {
                try await runBlocking { try MystifyFFI.addToQueue(track) }
                showToast("Added to queue")
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func playNext(_ track: Track) {
        if isControllingRemote {
            Task {
                do {
                    try await runBlocking { try MystifyFFI.connectRemoteCommand(action: "play_next", argStr: track.uri) }
                    showToast("Playing next on remote device")
                } catch {
                    bannerError = error.localizedDescription
                }
            }
            return
        }
        Task {
            do {
                try await runBlocking { try MystifyFFI.playNext(track) }
                showToast("Playing next")
                refreshAllLiveState()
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
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func clearQueue() {
        Task {
            do {
                try await runBlocking { try MystifyFFI.clearQueue() }
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func triggerAbRepeat(_ action: String) {
        Task {
            do {
                try await runBlocking { try MystifyFFI.setAbRepeat(action: action) }
                refreshAllLiveState()
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func setSleepTimer(_ option: SleepTimerOption) {
        sleepTimer = option
        sleepCountdownTimer?.invalidate()
        sleepCountdownTimer = nil
        sleepSecondsRemaining = 0

        let endTrack = option == .endOfTrack
        Task {
            try? await runBlocking { try MystifyFFI.setSleepAtEnd(endTrack) }
        }

        if let totalSec = option.seconds {
            sleepSecondsRemaining = totalSec
            sleepCountdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
                Task { @MainActor in
                    guard let self else {
                        timer.invalidate()
                        return
                    }
                    if self.sleepSecondsRemaining <= 1 {
                        timer.invalidate()
                        self.sleepSecondsRemaining = 0
                        self.sleepTimer = .off
                        self.setPaused(true)
                        self.showToast("Sleep timer paused playback")
                    } else {
                        self.sleepSecondsRemaining -= 1
                    }
                }
            }
            showToast("Sleep timer: \(option.label)")
        } else if endTrack {
            showToast("Will pause at end of track")
        }
    }

    /* ==================== Likes ==================== */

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

    /* ==================== Audio DSP, Storage & Proxy Settings ==================== */

    func updateDeviceName(_ newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        deviceName = clean
        UserDefaults.standard.set(clean, forKey: "mystify.deviceName")
        Task {
            try? await runBlocking { try MystifyFFI.setDeviceName(clean) }
            showToast("Device name saved (applies on next reconnect)")
        }
    }

    func updateAudioQuality(_ option: AudioQualityOption) {
        audioQuality = option
        UserDefaults.standard.set(option.rawValue, forKey: "mystify.audioQuality")
        Task {
            do {
                _ = try await runBlocking { try MystifyFFI.setAudioQuality(option) }
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func applyLoudness() {
        UserDefaults.standard.set(loudnessOption.rawValue, forKey: "mystify.loudness")
        let lufs = loudnessOption.lufsValue
        Task {
            do {
                try await runBlocking {
                    try MystifyFFI.setLoudness(enabled: lufs != nil, targetLufs: lufs ?? -14.0)
                }
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func applyShuffleMode() {
        UserDefaults.standard.set(shuffleMode.rawValue, forKey: "mystify.shuffleMode")
        let mode = shuffleMode
        Task {
            do {
                try await runBlocking { try MystifyFFI.setShuffleMode(mode) }
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func applyEqualizer() {
        let d = UserDefaults.standard
        d.set(eqEnabled, forKey: "mystify.eqEnabled")
        d.set(eqProMode, forKey: "mystify.eqProMode")
        d.set(eqGains.map { Double($0) }, forKey: "mystify.eqGains")
        d.set(eqAutoPreamp, forKey: "mystify.eqAutoPreamp")
        d.set(eqPreampDb, forKey: "mystify.eqPreampDb")
        d.set(eqEffect.rawValue, forKey: "mystify.eqEffect")
        d.set(pitchSemitones, forKey: "mystify.pitchSemitones")
        d.set(pitchCurrentOnly, forKey: "mystify.pitchCurrentOnly")

        let basicIndices = [1, 3, 5, 7, 8, 11]
        let gainsToSend: [Float] = eqProMode ? eqGains : basicIndices.map { eqGains[$0] }
        let payload = EqConfigPayload(
            enabled: eqEnabled,
            gains: gainsToSend,
            auto_preamp: eqAutoPreamp,
            preamp_db: eqPreampDb,
            effect_index: eqEffect.rawValue,
            pitch_semitones: pitchSemitones,
            pitch_current_only: pitchCurrentOnly
        )
        Task {
            do {
                let res = try await runBlocking { try MystifyFFI.setEqConfig(payload) }
                eqMeasuredPreampDb = res.preamp_db
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func applyTransitions() {
        let d = UserDefaults.standard
        d.set(gaplessEnabled, forKey: "mystify.gapless")
        d.set(crossfadeSeconds, forKey: "mystify.crossfadeSeconds")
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

    func applyPlaybackOptions() {
        let d = UserDefaults.standard
        d.set(smartCrossfade, forKey: "mystify.smartCrossfade")
        d.set(manualCrossfade, forKey: "mystify.manualCrossfade")
        d.set(keepQueue, forKey: "mystify.keepQueue")
        d.set(pauseOnDisconnect, forKey: "mystify.pauseOnDisconnect")
        d.set(autoAdvance, forKey: "mystify.autoAdvance")

        let payload = PlaybackOptionsPayload(
            smart_crossfade: smartCrossfade,
            manual_crossfade: manualCrossfade,
            keep_queue: keepQueue,
            pause_on_disconnect: pauseOnDisconnect,
            auto_advance: autoAdvance
        )
        Task {
            do {
                try await runBlocking { try MystifyFFI.setPlaybackOptions(payload) }
            } catch {
                bannerError = error.localizedDescription
            }
        }
    }

    func refreshCacheStats() async {
        if let stats = try? await runBlocking({ try MystifyFFI.cacheStats() }) {
            cacheStats = stats
        }
    }

    func clearAudioCache() async {
        do {
            try await runBlocking { try MystifyFFI.clearCache() }
            await refreshCacheStats()
            showToast("Audio cache cleared")
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func updateCacheLimit(mb: UInt64) {
        cacheLimitMB = mb
        UserDefaults.standard.set(Int(mb), forKey: "mystify.cacheLimitMB")
        Task {
            try? await runBlocking { try MystifyFFI.setCacheLimitMB(mb) }
            await refreshCacheStats()
        }
    }

    func saveProxySettings() async {
        let settings = proxySettings
        do {
            proxySettings = try await runBlocking { try MystifyFFI.setProxy(settings) }
            showToast("Proxy settings saved")
        } catch {
            bannerError = error.localizedDescription
        }
    }

    /* ==================== Lyrics & Live State Polling ==================== */

    func loadLyricsForCurrentTrack() async {
        let uri = isControllingRemote ? (connect.remote_playback?.track_uri ?? "") : (snapshot.now_playing?.uri ?? "")
        guard !uri.isEmpty else {
            currentLyrics = nil
            lyricsTrackURI = nil
            return
        }
        if lyricsTrackURI == uri && currentLyrics != nil { return }
        isLoadingLyrics = true
        lyricsTrackURI = uri
        lyricOffsetMs = UserDefaults.standard.integer(forKey: "mystify.lyricOffset.\(uri)")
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

    func adjustLyricOffset(deltaMs: Int) {
        lyricOffsetMs = max(-5000, min(5000, lyricOffsetMs + deltaMs))
        if let uri = lyricsTrackURI {
            UserDefaults.standard.set(lyricOffsetMs, forKey: "mystify.lyricOffset.\(uri)")
        }
    }

    func refreshAllLiveState() {
        guard isAuthenticated else { return }
        Task.detached(priority: .userInitiated) {
            let snap = try? MystifyFFI.playerSnapshot()
            let conn = try? MystifyFFI.connectState()
            let jamS = try? MystifyFFI.jamState()
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let snap {
                    self.snapshot = snap
                    if !self.isControllingRemote {
                        NowPlayingManager.shared.update(snapshot: snap)
                    }
                    if let uri = snap.now_playing?.uri, uri != self.lastLoadedTrackURI {
                        self.lastLoadedTrackURI = uri
                        self.currentLyrics = nil
                        self.lyricsTrackURI = nil
                        self.checkLikedStatus(for: [uri])
                    }
                }
                if let conn {
                    self.connect = conn
                }
                if let jamS {
                    self.jam = jamS
                }
            }
        }
    }

    private func startPlayheadTimer() {
        playheadTimer?.invalidate()
        playheadTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isAuthenticated else { return }
                if self.snapshot.isActivelyPlaying || self.snapshot.audio_loading || self.isControllingRemote {
                    self.refreshAllLiveState()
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

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
