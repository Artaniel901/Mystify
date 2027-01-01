import SwiftUI

struct WhatsNewView: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager
    @State private var filter = 0 // 0 = All, 1 = Albums, 2 = Singles

    private var filtered: [Card] {
        switch filter {
        case 1:
            return store.whatsNewCards.filter { $0.subtitle.localizedCaseInsensitiveContains("album") }
        case 2:
            return store.whatsNewCards.filter {
                $0.subtitle.localizedCaseInsensitiveContains("single") || $0.subtitle.localizedCaseInsensitiveContains("ep")
            }
        default:
            return store.whatsNewCards
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Picker("Filter", selection: $filter) {
                    Text("All").tag(0)
                    Text("Albums").tag(1)
                    Text("Singles & EPs").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                if store.isLoadingWhatsNew && store.whatsNewCards.isEmpty {
                    ProgressView("Loading new releases...")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else if filtered.isEmpty {
                    Text("No recent releases found from artists you follow.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else {
                    ForEach(filtered) { card in
                        NavigationLink(value: CollectionTarget.album(uri: card.uri, title: card.title)) {
                            HStack(spacing: 14) {
                                ArtworkView(imageSet: card.art, size: 62, cornerRadius: 12, targetWidth: 220)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(card.title)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    if !card.subtitle.isEmpty {
                                        Text(card.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.7))
                                            .lineLimit(2)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .mystifyGlassCard(cornerRadius: 16)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 16)
                    }
                }
                Spacer(minLength: 90)
            }
            .padding(.top, 10)
        }
        .background(MystifyBackdrop(dynamicColor: store.snapshot.now_playing?.accentColor))
        .navigationTitle("What's New")
        .task {
            if store.whatsNewCards.isEmpty {
                await store.loadWhatsNew()
            }
        }
        .refreshable {
            await store.loadWhatsNew()
        }
    }
}

struct FriendActivityView: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager

    private var accent: Color {
        theme.activeAccent(for: store.snapshot.now_playing)
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if store.isLoadingFriends && store.friendsActivity.isEmpty {
                    ProgressView("Loading friend activity...")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else if store.friendsActivity.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "person.2.slash")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("No recent friend activity available.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 70)
                } else {
                    ForEach(store.friendsActivity) { item in
                        HStack(spacing: 12) {
                            if let url = URL(string: item.album_image), !item.album_image.isEmpty {
                                AsyncImage(url: url) { img in
                                    img.resizable().scaledToFill()
                                } placeholder: {
                                    Color(white: 0.18)
                                }
                                .frame(width: 54, height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            } else {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.white.opacity(0.1))
                                    .frame(width: 54, height: 54)
                                    .overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(item.user_name)
                                        .font(.subheadline.bold())
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Spacer()
                                    HStack(spacing: 4) {
                                        if item.playing {
                                            Image(systemName: "waveform")
                                                .font(.caption2)
                                                .foregroundStyle(accent)
                                        }
                                        Text(item.playing ? "Now" : item.age_label)
                                            .font(.caption2)
                                            .foregroundStyle(item.playing ? accent : .secondary)
                                    }
                                }
                                Text(item.track_name)
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .lineLimit(1)
                                Text("\(item.artist_name)\(item.context_name.isEmpty ? "" : " • \(item.context_name)")")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.62))
                                    .lineLimit(1)
                            }
                        }
                        .padding(12)
                        .mystifyGlassCard(cornerRadius: 16)
                        .padding(.horizontal, 16)
                    }
                }
                Spacer(minLength: 90)
            }
            .padding(.top, 10)
        }
        .background(MystifyBackdrop(dynamicColor: store.snapshot.now_playing?.accentColor))
        .navigationTitle("Friend Activity")
        .task {
            await store.loadFriends()
        }
        .refreshable {
            await store.loadFriends()
        }
    }
}
