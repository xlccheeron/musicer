import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: CrossfadePlayer
    @State private var query = ""

    private var results: [Track] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        return library.tracks.filter {
            $0.title.lowercased().contains(q)
                || $0.artist.lowercased().contains(q)
                || $0.album.lowercased().contains(q)
                || ($0.lyricsText?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        List {
            if query.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("搜索歌曲、歌手、专辑或歌词").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 60)
                .listRowSeparator(.hidden)
            } else if results.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "note.text").font(.system(size: 36, weight: .light)).foregroundStyle(.tertiary)
                    Text("没有找到匹配的内容").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 60)
                .listRowSeparator(.hidden)
            } else {
                Section("结果 · \(results.count)") {
                    ForEach(results) { TrackRow(track: $0) }
                }
            }
        }
        .listStyle(.plain)
        // 只有悬浮迷你播放器可见时才让出底部空间
        .playbackBarInset(isVisible: player.currentTrack != nil)
        .navigationTitle("搜索")
        .searchable(text: $query, prompt: "歌曲、歌手、歌词")
    }
}
