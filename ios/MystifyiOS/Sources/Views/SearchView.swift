import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if store.isSearching {
                    ProgressView("Searching Spotify...")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else if let data = store.searchData {
                    if let top = data.top {
                        topResultSection(top)
                    }

                    if !data.tracks.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Songs")
                                .font(.title3.bold())
                                .padding(.horizontal, 16)
                            ForEach(Array(data.tracks.prefix(15).enumerated()), id: \.element.id) { idx, track in
                                TrackRowView(track: track, index: idx, showArtwork: true) {
                                    store.playContext(
                                        label: "Search: \(data.query)",
                                        uri: "mystify:search:\(data.query)",
                                        tracks: data.tracks,
                                        startIndex: idx
                                    )
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }

                    if !data.albums.isEmpty {
                        cardShelf(title: "Albums", cards: data.albums)
                    }
                    if !data.artists.isEmpty {
                        cardShelf(title: "Artists", cards: data.artists)
                    }
                    if !data.playlists.isEmpty {
                        cardShelf(title: "Playlists", cards: data.playlists)
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("Search tracks, albums, artists, or playlists")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                }

                Spacer(minLength: 90)
            }
            .padding(.top, 8)
        }
        .background(MystifyBackdrop(dynamicColor: store.snapshot.now_playing?.accentColor))
        .navigationTitle("Search")
        .searchable(text: $store.searchQuery, prompt: "Songs, artists, albums...")
        .onSubmit(of: .search) {
            Task { await store.runSearch() }
        }
    }

    @ViewBuilder
    private func topResultSection(_ top: TopResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Top Result")
                .font(.title3.bold())
                .padding(.horizontal, 16)

            switch top {
            case .track(let track):
                Button {
                    store.playTrack(track)
                } label: {
                    HStack(spacing: 14) {
                        ArtworkView(imageSet: track.art, size: 68, cornerRadius: 12, targetWidth: 240)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.title)
                                .font(.headline)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text("Song • \(track.artist_names)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(theme.activeAccent(for: store.snapshot.now_playing))
                    }
                    .padding(14)
                    .mystifyGlassCard(cornerRadius: 18)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)

            case .card(let card):
                if let target = targetForCard(card) {
                    NavigationLink(value: target) {
                        topCardTile(card)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                } else {
                    topCardTile(card)
                        .padding(.horizontal, 16)
                }
            }
        }
    }

    private func topCardTile(_ card: Card) -> some View {
        HStack(spacing: 14) {
            ArtworkView(imageSet: card.art, size: 68, cornerRadius: 12, isRound: card.round || card.kind == .artist, targetWidth: 240)
            VStack(alignment: .leading, spacing: 4) {
                Text(card.title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(card.kind.rawValue)\(card.subtitle.isEmpty ? "" : " • \(card.subtitle)")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func cardShelf(title: String, cards: [Card]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.bold())
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(cards) { card in
                        if let target = targetForCard(card) {
                            NavigationLink(value: target) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ArtworkView(
                                        imageSet: card.art,
                                        size: 136,
                                        cornerRadius: 12,
                                        isRound: card.round || card.kind == .artist,
                                        targetWidth: 300
                                    )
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
                                .frame(width: 136, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func targetForCard(_ card: Card) -> CollectionTarget? {
        switch card.kind {
        case .playlist: return .playlist(uri: card.uri, title: card.title)
        case .album: return .album(uri: card.uri, title: card.title)
        case .artist: return .artist(uri: card.uri, name: card.title)
        case .track, .other: return nil
        }
    }
}
