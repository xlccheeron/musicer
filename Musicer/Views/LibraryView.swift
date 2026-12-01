import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: CrossfadePlayer
    @EnvironmentObject private var settings: SettingsStore
    @State private var showingFiles = false
    @State private var showingFolder = false

    /// 统一的字母顺序比较：跟随系统 locale，中文按拼音排序，忽略大小写。
    private func isAlphabeticallyBefore(_ lhs: String, _ rhs: String) -> Bool {
        lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
    }

    /// 歌曲按标题字母顺序；同名时依次按歌手、id 稳定排序，避免顺序抖动。
    private func isTrackBefore(_ lhs: Track, _ rhs: Track) -> Bool {
        let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
        let artistOrder = lhs.artist.localizedCaseInsensitiveCompare(rhs.artist)
        if artistOrder != .orderedSame { return artistOrder == .orderedAscending }
        return lhs.id < rhs.id
    }

    private var sortedTracks: [Track] {
        library.tracks.sorted(by: isTrackBefore)
    }

    private var albums: [AlbumGroup] {
        // 同名专辑在不同艺术家名下是不同实体，不能只按专辑名合并。
        let grouped = Dictionary(grouping: library.tracks) { "\($0.artist)\u{1F}\($0.album)" }
        return grouped.map { _, tracks in
            // 分组本身无序，固定取标题字母序最前的一首作代表，避免副标题/封面每次刷新跳变
            let representative = tracks.min { isTrackBefore($0, $1) }
            return AlbumGroup(
                id: "\(representative?.artist ?? "")\u{1F}\(representative?.album ?? "")",
                name: representative?.album ?? "",
                artist: representative?.artist ?? "",
                artwork: representative?.artworkData,
                count: tracks.count
            )
        }
        .sorted {
            $0.name == $1.name
                ? isAlphabeticallyBefore($0.artist, $1.artist)
                : isAlphabeticallyBefore($0.name, $1.name)
        }
    }

    private var artists: [ArtistGroup] {
        let grouped = Dictionary(grouping: library.tracks) { $0.artist }
        return grouped.map { name, tracks in
            ArtistGroup(name: name, count: tracks.count)
        }
        .sorted { isAlphabeticallyBefore($0.name, $1.name) }
    }

    var body: some View {
        Group {
            if library.isLoading {
                // 读取资料库时给出明确反馈，避免看起来像卡白屏
                VStack(spacing: 14) {
                    ProgressView()
                    Text("正在读取资料库…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .systemGroupedBackground))
            } else if library.tracks.isEmpty {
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
                                        ArtworkView(data: track.artworkData, size: 140, radius: 10, cacheKey: track.id)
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
                    .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
                }

                if settings.showAllSongs {
                    Section("歌曲") {
                        ForEach(sortedTracks) { track in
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
                                ForEach(albums) { album in
                                    VStack(alignment: .leading, spacing: 8) {
                                        ArtworkView(data: album.artwork, size: 140, radius: 10, cacheKey: album.id)
                                        Text(album.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                        Text("\(album.artist) · \(album.count) 首").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    .frame(width: 140)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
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
        // 只有悬浮迷你播放器可见时才让出底部空间
        .playbackBarInset(isVisible: player.currentTrack != nil)
    }
}

private struct AlbumGroup: Identifiable {
    let id: String
    let name: String
    let artist: String
    let artwork: Data?
    let count: Int
}

private struct ArtistGroup {
    let name: String
    let count: Int
}

