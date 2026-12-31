import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: MystifyStore

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if let home = store.homeData {
                    if !home.chips.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                chipButton(id: "", label: "All")
                                ForEach(home.chips) { chip in
                                    chipButton(id: chip.id, label: chip.label)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }

                    ForEach(home.sections) { section in
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                if !section.subtitle.isEmpty {
                                    Text(section.subtitle.uppercased())
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                                Text(section.title)
                                    .font(.title3.bold())
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 16)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 14) {
                                    ForEach(section.cards) { card in
                                        homeCardView(card)
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }
                } else if store.isLoadingHome {
                    ProgressView("Loading your feed...")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                } else {
                    VStack(spacing: 12) {
                        Text("Could not load Home")
                            .font(.headline)
                        Button("Retry") {
                            Task { await store.loadHome(facet: store.selectedHomeFacet) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                }

                Spacer(minLength: 90)
            }
            .padding(.top, 8)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(store.homeData?.greeting.isEmpty == false ? store.homeData!.greeting : "Home")
        .refreshable {
            await store.loadHome(facet: store.selectedHomeFacet)
        }
    }

    private func chipButton(id: String, label: String) -> some View {
        let selected = store.selectedHomeFacet == id
        return Button {
            Task { await store.loadHome(facet: id) }
        } label: {
            Text(label)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(selected ? .black : .white)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(
                    selected ? Color.white : Color.white.opacity(0.12),
                    in: Capsule()
                )
        }
    }

    @ViewBuilder
    private func homeCardView(_ card: Card) -> some View {
        if let target = collectionTarget(for: card) {
            NavigationLink(value: target) {
                cardBody(card)
            }
            .buttonStyle(.plain)
        } else if let track = card.track {
            Button {
                store.playTrack(track)
            } label: {
                cardBody(card)
            }
            .buttonStyle(.plain)
        } else {
            cardBody(card)
        }
    }

    private func cardBody(_ card: Card) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ArtworkView(
                imageSet: card.art,
                size: 148,
                cornerRadius: 12,
                isRound: card.round || card.kind == .artist,
                targetWidth: 320
            )
            Text(card.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            if !card.subtitle.isEmpty {
                Text(card.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(width: 148, alignment: .leading)
    }

    private func collectionTarget(for card: Card) -> CollectionTarget? {
        switch card.kind {
        case .playlist:
            return .playlist(uri: card.uri, title: card.title)
        case .album:
            return .album(uri: card.uri, title: card.title)
        case .artist:
            return .artist(uri: card.uri, name: card.title)
        case .track, .other:
            return nil
        }
    }
}
