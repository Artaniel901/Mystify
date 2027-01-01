import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var store: MystifyStore
    @EnvironmentObject private var theme: ThemeManager
    @State private var selectedTab = 0
    @State private var showNowPlaying = false
    @State private var showConnectJam = false

    private var activeTint: Color {
        theme.activeAccent(for: store.snapshot.now_playing)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                NavigationStack {
                    HomeView(onOpenConnect: { showConnectJam = true })
                        .navigationDestination(for: CollectionTarget.self) { target in
                            CollectionDetailView(target: target)
                        }
                }
                .tabItem {
                    Label("Home", systemImage: "house.fill")
                }
                .tag(0)

                NavigationStack {
                    SearchView()
                        .navigationDestination(for: CollectionTarget.self) { target in
                            CollectionDetailView(target: target)
                        }
                }
                .tabItem {
                    Label("Search", systemImage: "magnifyingglass")
                }
                .tag(1)

                NavigationStack {
                    LibraryView()
                        .navigationDestination(for: CollectionTarget.self) { target in
                            CollectionDetailView(target: target)
                        }
                }
                .tabItem {
                    Label("Library", systemImage: "books.vertical.fill")
                }
                .tag(2)

                NavigationStack {
                    SettingsView(onOpenConnect: { showConnectJam = true })
                }
                .tabItem {
                    Label("Settings", systemImage: "slider.horizontal.3")
                }
                .tag(3)
            }
            .tint(activeTint)

            if store.snapshot.now_playing != nil || store.isControllingRemote {
                MiniPlayerBar(
                    onTapOpen: { showNowPlaying = true },
                    onTapDevices: { showConnectJam = true }
                )
                .padding(.bottom, 54)
            }
        }
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingSheetView(onOpenConnect: {
                showNowPlaying = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    showConnectJam = true
                }
            })
            .environmentObject(store)
            .environmentObject(theme)
        }
        .sheet(isPresented: $showConnectJam) {
            ConnectJamSheetView()
                .environmentObject(store)
                .environmentObject(theme)
        }
    }
}
