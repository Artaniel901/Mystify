import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var store: MystifyStore
    @State private var selectedTab = 0
    @State private var showNowPlaying = false

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                NavigationStack {
                    HomeView()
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
                    SettingsView()
                }
                .tabItem {
                    Label("Settings", systemImage: "slider.horizontal.3")
                }
                .tag(3)
            }
            .tint(Color(red: 0.68, green: 0.54, blue: 1.0))

            if store.snapshot.now_playing != nil {
                MiniPlayerBar {
                    showNowPlaying = true
                }
                .padding(.bottom, 54)
            }
        }
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingSheetView()
                .environmentObject(store)
        }
    }
}
