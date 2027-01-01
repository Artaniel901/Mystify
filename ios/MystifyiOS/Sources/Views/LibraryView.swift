import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager
    @State private var filterText = ""

    private var filteredItems: [LibraryItem] {
        let items = store.libraryData?.items ?? []
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.subtitle.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        List {
            NavigationLink(value: CollectionTarget.likedSongs) {
                HStack(spacing: 14) {
                    ZStack {
                        LinearGradient(
                            colors: [Color(red: 0.32, green: 0.22, blue: 0.88), Color(red: 0.62, green: 0.86, blue: 0.84)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Image(systemName: "heart.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
                    }
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Liked Songs")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                        Text("Your saved tracks")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Color.clear)

            if store.isLoadingLibrary && filteredItems.isEmpty {
                ProgressView("Loading library...")
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }

            ForEach(filteredItems.filter { $0.kind != .likedSongs }) { item in
                if let target = targetFor(item) {
                    NavigationLink(value: target) {
                        libraryRow(item)
                    }
                    .listRowBackground(Color.clear)
                }
            }

            Color.clear
                .frame(height: 80)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(MystifyBackdrop(dynamicColor: store.snapshot.now_playing?.accentColor))
        .navigationTitle("Your Library")
        .searchable(text: $filterText, prompt: "Filter playlists, albums, artists")
        .refreshable {
            await store.loadLibrary()
        }
    }

    private func libraryRow(_ item: LibraryItem) -> some View {
        HStack(spacing: 14) {
            ArtworkView(
                imageSet: item.art,
                size: 52,
                cornerRadius: 10,
                isRound: item.kind == .artist,
                targetWidth: 180
            )
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if item.pinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(theme.activeAccent(for: store.snapshot.now_playing))
                    }
                    Text(item.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                Text(item.subtitle.isEmpty ? item.kind.rawValue : item.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }

    private func targetFor(_ item: LibraryItem) -> CollectionTarget? {
        switch item.kind {
        case .likedSongs:
            return .likedSongs
        case .playlist:
            return .playlist(uri: item.uri, title: item.name)
        case .album:
            return .album(uri: item.uri, title: item.name)
        case .artist:
            return .artist(uri: item.uri, name: item.name)
        default:
            return nil
        }
    }
}
