import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: CrossfadePlayer
    @EnvironmentObject private var settings: SettingsStore
    @State private var showingFiles = false
    @State private var showingFolder = false

    private var albums: [AlbumGroup] {
        let grouped = Dictionary(grouping: library.tracks) { $0.album }
        return grouped.map { name, tracks in
            AlbumGroup(name: name, artist: tracks.first?.artist ?? "", artwork: tracks.first?.artworkData, count: tracks.count, date: tracks.first?.dateAdded ?? .distantPast)
        }
        .sorted { $0.date > $1.date }
    }

    private var artists: [ArtistGroup] {
        let grouped = Dictionary(grouping: library.tracks) { $0.artist }
        return grouped.map { name, tracks in
            ArtistGroup(name: name, count: tracks.count, artwork: tracks.first?.artworkData)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        Group {
            if library.tracks.isEmpty {
                // 导入入口统一由「设置 - 媒体库」接管，资料库为空时保持空白
                Color(uiColor: .systemGroupedBackground)
                    .ignoresSafeArea()
            } else {
                contentList
            }
        }
        .navigationTitle("资料库")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showingFiles = true } label: { Label("添加歌曲", systemImage: "music.note") }
                    Button { showingFolder = true } label: { Label("添加文件夹", systemImage: "folder") }
                } label: {
                    Image(systemName: "plus").font(.body.weight(.semibold))
                }
            }
        }
        .sheet(isPresented: $showingFiles) {
            DocumentPicker(kind: .files) { urls in
                Task { @MainActor in await library.addFiles(urls) }
            }
        }
        .sheet(isPresented: $showingFolder) {
            DocumentPicker(kind: .folder) { urls in
                guard let folder = urls.first else { return }
                Task { @MainActor in await library.addFolder(folder) }
            }
        }
        .alert("提示", isPresented: Binding(
            get: { library.message != nil },
            set: { if !$0 { library.message = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(library.message ?? "")
        }
    }

    private var contentList: some View {
        List {
            Section("最近添加") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(Array(library.tracks.prefix(10))) { track in
                                Button { player.play(track) } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        ArtworkView(data: track.artworkData, size: 140, radius: 10)
                                        Text(track.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                        Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                                .frame(width: 140)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                }

                if settings.showAllSongs {
                    Section("歌曲") {
                        ForEach(library.tracks) { track in
                            TrackRow(track: track)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) { library.remove(track) } label: {
                                        Label("移除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                }

                if settings.showAlbums {
                    Section("专辑") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 16) {
                                ForEach(albums, id: \.name) { album in
                                    VStack(alignment: .leading, spacing: 8) {
                                        ArtworkView(data: album.artwork, size: 140, radius: 10)
                                        Text(album.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                        Text("\(album.artist) · \(album.count) 首").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    .frame(width: 140)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    }
                }

                if settings.showArtists {
                    Section("歌手") {
                        ForEach(artists, id: \.name) { artist in
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle().fill(MusicTheme.gradient.opacity(0.9))
                                    Image(systemName: "person.fill").foregroundStyle(.white)
                                }
                                .frame(width: 42, height: 42)
                                VStack(alignment: .leading) {
                                    Text(artist.name).font(.body)
                                    Text("\(artist.count) 首歌曲").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
        }
        .listStyle(.plain)
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 66) } // 给悬浮迷你播放器留位
    }
}

private struct AlbumGroup {
    let name: String
    let artist: String
    let artwork: Data?
    let count: Int
    let date: Date
}

private struct ArtistGroup {
    let name: String
    let count: Int
    let artwork: Data?
}

