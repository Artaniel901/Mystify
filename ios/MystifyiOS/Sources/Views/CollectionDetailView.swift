import SwiftUI

struct CollectionDetailView: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager
    let target: CollectionTarget

    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var playlistPage: PlaylistPage?
    @State private var albumPage: AlbumPage?
    @State private var artistPage: ArtistPage?

    private var navTitle: String {
        switch target {
        case .likedSongs: return "Liked Songs"
        case .playlist(_, let title): return title
        case .album(_, let title): return title
        case .artist(_, let name): return name
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if isLoading {
                    ProgressView("Loading...")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 90)
                } else if let err = errorMessage {
                    VStack(spacing: 12) {
                        Text(err)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Retry") {
                            Task { await loadData() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                    .padding(.horizontal, 24)
                } else if let pl = playlistPage {
                    headerView(
                        title: pl.title,
                        subtitle: pl.owner.isEmpty ? "\(pl.tracks.count) tracks" : "By \(pl.owner) • \(pl.tracks.count) tracks",
                        art: pl.art,
                        accent: MystifyFormat.color(from: pl.color),
                        isRound: false,
                        tracks: pl.tracks,
                        contextURI: pl.uri
                    )
                    trackList(tracks: pl.tracks, label: pl.title, uri: pl.uri, showArt: true)
                } else if let album = albumPage {
                    headerView(
                        title: album.title,
                        subtitle: "\(album.artist_names)\(album.year.isEmpty ? "" : " • \(album.year)")",
                        art: album.art,
                        accent: MystifyFormat.color(from: album.color),
                        isRound: false,
                        tracks: album.tracks,
                        contextURI: album.uri
                    )
                    trackList(tracks: album.tracks, label: album.title, uri: album.uri, showArt: false)
                } else if let artist = artistPage {
                    headerView(
                        title: artist.name,
                        subtitle: artist.monthly_listeners > 0
                            ? "\(artist.monthly_listeners.formatted()) monthly listeners"
                            : "Artist",
                        art: artist.art,
                        accent: MystifyFormat.color(from: artist.color),
                        isRound: true,
                        tracks: artist.top_tracks,
                        contextURI: artist.uri
                    )
                    if !artist.top_tracks.isEmpty {
                        Text("Popular")
                            .font(.title3.bold())
                            .padding(.horizontal, 16)
                        trackList(tracks: artist.top_tracks, label: artist.name, uri: artist.uri, showArt: true)
                    }
                    if !artist.albums.isEmpty {
                        discographyShelf(title: "Albums", cards: artist.albums)
                    }
                    if !artist.singles.isEmpty {
                        discographyShelf(title: "Singles & EPs", cards: artist.singles)
                    }
                }

                Spacer(minLength: 96)
            }
        }
        .background(MystifyBackdrop(dynamicColor: store.snapshot.now_playing?.accentColor))
        .navigationTitle(navTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadData()
        }
    }

    private func headerView(
        title: String,
        subtitle: String,
        art: ImageSet,
        accent: Color?,
        isRound: Bool,
        tracks: [Track],
        contextURI: String
    ) -> some View {
        VStack(spacing: 16) {
            ArtworkView(imageSet: art, size: 210, cornerRadius: 16, isRound: isRound, targetWidth: 640)
                .shadow(color: (accent ?? .purple).opacity(0.4), radius: 24, y: 10)

            VStack(spacing: 4) {
                Text(title)
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)

            HStack(spacing: 12) {
                Button {
                    guard !tracks.isEmpty else { return }
                    store.playContext(label: title, uri: contextURI, tracks: tracks, startIndex: 0)
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent ?? theme.preset.accent)
                .foregroundStyle(.black)
                .disabled(tracks.isEmpty)

                Button {
                    guard !tracks.isEmpty else { return }
                    let randomStart = Int.random(in: 0..<tracks.count)
                    store.playContext(label: title, uri: contextURI, tracks: tracks, startIndex: randomStart)
                    if !store.snapshot.shuffle {
                        store.toggleShuffle()
                    }
                } label: {
                    Label("Shuffle", systemImage: "shuffle")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
                .buttonStyle(.bordered)
                .tint(.white)
                .disabled(tracks.isEmpty)
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 16)
    }

    private func trackList(tracks: [Track], label: String, uri: String, showArt: Bool) -> some View {
        LazyVStack(spacing: 6) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
                TrackRowView(track: track, index: idx, showArtwork: showArt) {
                    store.playContext(label: label, uri: uri, tracks: tracks, startIndex: idx)
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func discographyShelf(title: String, cards: [Card]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.bold())
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(cards) { card in
                        NavigationLink(value: CollectionTarget.album(uri: card.uri, title: card.title)) {
                            VStack(alignment: .leading, spacing: 6) {
                                ArtworkView(imageSet: card.art, size: 132, cornerRadius: 10, targetWidth: 300)
                                Text(card.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                if !card.subtitle.isEmpty {
                                    Text(card.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 132, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func loadData() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            switch target {
            case .likedSongs:
                let page = try await store.fetchLikedSongs()
                playlistPage = page
                store.checkLikedStatus(for: Array(page.tracks.prefix(50).map(\.uri)))
            case .playlist(let uri, _):
                let page = try await store.fetchPlaylist(uri: uri)
                playlistPage = page
                store.checkLikedStatus(for: Array(page.tracks.prefix(50).map(\.uri)))
            case .album(let uri, _):
                let page = try await store.fetchAlbum(uri: uri)
                albumPage = page
                store.checkLikedStatus(for: page.tracks.map(\.uri))
            case .artist(let uri, _):
                let page = try await store.fetchArtist(uri: uri)
                artistPage = page
                store.checkLikedStatus(for: page.top_tracks.map(\.uri))
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
