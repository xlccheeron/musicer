import Foundation

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var sources: [MediaSource] = []
    /// 读取中（避免启动时先闪一下空态）
    @Published private(set) var isLoading = true
    /// 正在重新扫描文件夹
    @Published private(set) var isScanning = false
    @Published var message: String?

    private static let storageKey = "musicer.library.v1"
    private static let sourcesKey = "musicer.sources.v1"
    private static let audioExtensions: Set<String> = [
        "mp3", "m4a", "aac", "alac", "wav", "aiff", "aif", "flac", "ogg", "oga", "opus", "mp2", "m4b"
    ]

    private var records: [BookmarkRecord] = []
    private var paths: Set<String> = []
    private var scopedURLs: [URL] = []
    private var loaded = false

    func loadIfNeeded() async {
        guard !loaded else { return }
        loaded = true

        if let data = UserDefaults.standard.data(forKey: Self.sourcesKey),
           let decoded = try? JSONDecoder().decode([MediaSource].self, from: data) {
            sources = decoded
        }

        #if DEBUG
        if ProcessInfo.processInfo.environment["MUSICER_SAMPLE"] == "1" {
            await seedDebugSamples()
            isLoading = false
            return
        }
        #endif

        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([BookmarkRecord].self, from: data) else {
            isLoading = false
            return
        }
        records = decoded
        // 元数据读取（AVAsset + ID3 原始字节）放到后台执行，避免阻塞主线程造成启动白屏
        let loaded = await Task.detached(priority: .userInitiated) { () -> ([Track], Set<String>, [URL]) in
            var result: [Track] = []
            var foundPaths: Set<String> = []
            var scoped: [URL] = []
            for record in decoded {
                guard let url = Self.resolveBookmark(record.bookmarkData) else { continue }
                if url.startAccessingSecurityScopedResource() { scoped.append(url) }
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                foundPaths.insert(url.standardizedFileURL.path)
                result.append(await Self.buildTrack(
                    id: record.id, url: url, bookmark: record.bookmarkData,
                    date: record.dateAdded, sourceId: record.sourceId
                ))
            }
            return (result, foundPaths, scoped)
        }.value
        tracks = loaded.0.sorted { $0.dateAdded > $1.dateAdded }
        paths = loaded.1
        scopedURLs = loaded.2
        isLoading = false
    }

    /// 用户通过文件选择器选中的文件：asCopy = false，App 只拿到安全作用域 URL。
    func addFiles(_ urls: [URL], sourceName: String? = nil) async {
        guard !urls.isEmpty else { return }
        let source = MediaSource(
            id: UUID().uuidString,
            name: sourceName ?? (urls.count == 1 ? urls[0].lastPathComponent : "所选文件"),
            kind: .files,
            addedAt: Date()
        )
        await importInto(urls, source: source)
    }

    /// 统一的导入逻辑：文件与文件夹共用，避免生成两条来源记录
    private func importInto(_ urls: [URL], source: MediaSource) async {
        var added = 0
        var failed = 0
        for url in urls {
            guard Self.audioExtensions.contains(url.pathExtension.lowercased()) else { continue }
            let path = url.standardizedFileURL.path
            guard !paths.contains(path) else { continue }

            if url.startAccessingSecurityScopedResource() { scopedURLs.append(url) }
            guard FileManager.default.fileExists(atPath: url.path) else { failed += 1; continue }

            // iOS 的安全作用域由文件选择器授予，书签只需记录位置；读取时再调用 startAccessingSecurityScopedResource()
            guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
                failed += 1
                continue
            }

            let record = BookmarkRecord(id: UUID().uuidString, bookmarkData: bookmark, dateAdded: Date(), sourceId: source.id)
            records.append(record)
            paths.insert(path)
            tracks.append(await Self.buildTrack(id: record.id, url: url, bookmark: bookmark, date: record.dateAdded, sourceId: source.id))
            added += 1
        }
        if added > 0 {
            sources.insert(source, at: 0)
            saveSources()
        }
        save()
        message = added > 0 ? "已添加 \(added) 首歌曲" : (failed > 0 ? "无法读取所选文件" : nil)
    }

    /// 添加文件夹时只遍历路径、读取元数据，从不移动或复制任何音频文件。
    func addFolder(_ folder: URL) async {
        // 用户选择器授权的 URL 会成功；普通文件 URL 无需作用域也可读取
        if folder.startAccessingSecurityScopedResource() { scopedURLs.append(folder) }
        guard let subpaths = try? FileManager.default.subpathsOfDirectory(atPath: folder.path) else {
            message = "无法读取该文件夹"
            return
        }
        let files = subpaths
            .filter { Self.audioExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted()
            .prefix(500)
            .map { folder.appendingPathComponent($0) }
        guard !files.isEmpty else {
            message = "该文件夹中没有可播放的音乐文件"
            return
        }
        let bookmark = try? folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let source = MediaSource(
            id: UUID().uuidString, name: folder.lastPathComponent, kind: .folder,
            addedAt: Date(), bookmarkData: bookmark
        )
        await importInto(Array(files), source: source)
    }

    /// 重新扫描已加入的文件夹来源：把文件夹里存在但已从媒体库移除的歌曲重新加回。
    func rescanSources() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        var added = 0
        var revisited = 0
        for source in sources where source.kind == .folder {
            revisited += 1
            guard let folderURL = folderURL(for: source) else { continue }

            if folderURL.startAccessingSecurityScopedResource() { scopedURLs.append(folderURL) }
            guard let subpaths = try? FileManager.default.subpathsOfDirectory(atPath: folderURL.path) else { continue }
            let files = subpaths
                .filter { Self.audioExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
                .sorted()
                .prefix(500)
                .map { folderURL.appendingPathComponent($0) }

            for url in files {
                let path = url.standardizedFileURL.path
                guard !paths.contains(path) else { continue }
                guard url.startAccessingSecurityScopedResource() else { continue }
                scopedURLs.append(url)
                guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
                    continue
                }
                let record = BookmarkRecord(
                    id: UUID().uuidString, bookmarkData: bookmark,
                    dateAdded: Date(), sourceId: source.id
                )
                records.append(record)
                paths.insert(path)
                tracks.append(await Self.buildTrack(
                    id: record.id, url: url, bookmark: bookmark,
                    date: record.dateAdded, sourceId: source.id
                ))
                added += 1
            }
        }

        guard added > 0 else {
            message = revisited > 0 ? "扫描完成，没有新增歌曲" : "还没有可扫描的文件夹来源"
            return
        }
        save()
        tracks.sort { $0.dateAdded > $1.dateAdded }
        message = "扫描完成，重新加入 \(added) 首歌曲"
    }

    /// 文件夹来源的 URL：优先用保存的书签，旧数据则从已有歌曲路径推导共同父目录
    private func folderURL(for source: MediaSource) -> URL? {
        if let data = source.bookmarkData, let url = Self.resolveBookmark(data) {
            return url
        }
        let paths = records
            .filter { $0.sourceId == source.id }
            .compactMap { Self.resolveBookmark($0.bookmarkData) }
            .map { $0.deletingLastPathComponent().standardizedFileURL.path }
        guard let first = paths.first else { return nil }
        var common = first
        for path in paths.dropFirst() {
            while !path.hasPrefix(common + "/") {
                guard let slash = common.lastIndex(of: "/") else { return nil }
                common = String(common[..<slash])
                if common.isEmpty { return nil }
            }
        }
        return URL(fileURLWithPath: common, isDirectory: true)
    }

    func remove(_ track: Track) {
        records.removeAll { $0.id == track.id }
        tracks.removeAll { $0.id == track.id }
        paths.remove(track.url.standardizedFileURL.path)
        save()
    }

    /// 移除整个来源（及其歌曲）
    func removeSource(_ source: MediaSource) {
        let ids = Set(records.filter { $0.sourceId == source.id }.map(\.id))
        for id in ids {
            if let track = tracks.first(where: { $0.id == id }) {
                paths.remove(track.url.standardizedFileURL.path)
            }
        }
        records.removeAll { ids.contains($0.id) }
        tracks.removeAll { ids.contains($0.id) }
        sources.removeAll { $0.id == source.id }
        save()
        saveSources()
    }

    func trackCount(for source: MediaSource) -> Int {
        tracks.filter { $0.sourceId == source.id }.count
    }

    private nonisolated static func buildTrack(id: String, url: URL, bookmark: Data, date: Date, sourceId: String?) async -> Track {
        let meta = await MetadataReader.read(url: url)
        return Track(
            id: id,
            url: url,
            bookmarkData: bookmark,
            title: meta.title ?? url.deletingPathExtension().lastPathComponent,
            artist: meta.artist ?? "未知艺术家",
            album: meta.album ?? "未知专辑",
            duration: meta.duration,
            artworkData: meta.artwork,
            lyricsText: meta.lyrics,
            dateAdded: date,
            codec: meta.codec,
            sampleRate: meta.sampleRate,
            isAtmos: meta.isAtmos,
            sourceId: sourceId
        )
    }

    private nonisolated static func resolveBookmark(_ data: Data) -> URL? {
        var stale = false
        return try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }

    private func saveSources() {
        guard let data = try? JSONEncoder().encode(sources) else { return }
        UserDefaults.standard.set(data, forKey: Self.sourcesKey)
    }

    #if DEBUG
    /// 仅调试用：通过 SIMCTL_CHILD_MUSICER_SAMPLE=1 启动即可加载 /tmp 下的示例歌曲，
    /// 正式版本不会包含任何内置音乐或复制行为。
    private func seedDebugSamples() async {
        let folder = URL(fileURLWithPath: "/tmp/musicer-samples")
        let names = ["song1.mp3", "song2.m4a", "song3.mp3", "song4.m4a", "song5.mp3", "song6.m4a",
                     "song7.mp3", "song8.m4a", "song9.m4a", "song10.mp3"]
        var result: [Track] = []
        for (i, name) in names.enumerated() {
            let url = folder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let meta = await MetadataReader.read(url: url)
            result.append(Track(
                id: "debug-\(i)",
                url: url,
                bookmarkData: Data(),
                title: meta.title ?? name,
                artist: meta.artist ?? "未知艺术家",
                album: meta.album ?? "未知专辑",
                duration: meta.duration,
                artworkData: meta.artwork,
                lyricsText: meta.lyrics,
                dateAdded: Date().addingTimeInterval(-Double(i) * 3600),
                codec: meta.codec,
                sampleRate: meta.sampleRate,
                isAtmos: meta.isAtmos,
                sourceId: "debug-source"
            ))
        }
        tracks = result
        if sources.isEmpty {
            let source = MediaSource(id: "debug-source", name: "示例音乐", kind: .folder, addedAt: Date())
            sources = [source]
        }
    }
    #endif
}
