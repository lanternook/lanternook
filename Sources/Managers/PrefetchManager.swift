import Foundation
import Network
import SDWebImage

/// 帖子预加载：列表停止滚动后，后台按顺序预读屏内最多 8 个帖子的第一页并写入 CacheManager
/// （比正常缓存更长的 30 分钟有效期），顺带预取首楼少量缩略图；用户点进去直接命中缓存秒开。
/// 省电模式 / 低数据模式 / 计费网络（热点等）下自动暂停，对应 NG 的「帖子预加载」。
final class PrefetchManager {

    static let shared = PrefetchManager()

    /// 预取内容的缓存有效期（秒）
    static let prefetchTTL: TimeInterval = 30 * 60
    /// 列表停止滚动时最多预读屏内多少条
    static let maxVisibleThreads = 8
    /// 同时最多进行的预取任务数
    static let maxConcurrentTasks = 2
    /// 每条帖子最多预取几张首楼缩略图
    static let maxThumbnailsPerThread = 4
    private static let defaultsKey = "thread_prefetch_enabled"
    private static let previewImagesKey = "thread_preview_images_enabled"
    private static let cellularPrefetchKey = "thread_prefetch_cellular_enabled"
    /// 「显示预览图」开关变更通知（列表监听后立即刷新行）
    static let previewImagesDidChangeNotification = Notification.Name("ThreadPreviewImagesDidChange")
    /// 预加载相关设置（总开关 / 允许移动网络）变更通知
    static let settingsDidChangeNotification = Notification.Name("ThreadPrefetchSettingsDidChange")
    /// 清理缓存后通知列表刷新（去掉已预取标记和缩略图预览）
    static let cacheClearedNotification = Notification.Name("ThreadPrefetchCacheCleared")

    private let scheduler = DispatchQueue(label: "com.fourd4y.prefetch.scheduler")
    private let stateLock = NSLock()
    private let networkMonitor = PrefetchNetworkMonitor()

    // 以下只在 scheduler 队列读写
    private var pending: [ForumThread] = []
    private var scheduled = Set<Int>()
    private var runningCount = 0
    private var onPrefetchedHandler: ((Int) -> Void)?

    // 锁保护，任意线程可读
    private var prefetchedSnapshot = Set<Int>()
    /// 已预取的帖子缩略图地址（tid -> urls），列表行下方用它展示图片预览
    private var thumbnailsSnapshot: [Int: [URL]] = [:]

    /// 「帖子预加载」开关，默认开启
    var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.defaultsKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: Self.defaultsKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.defaultsKey)
            if !newValue { cancelPending() }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.settingsDidChangeNotification, object: nil)
            }
        }
    }

    /// 「允许移动网络预加载」开关，默认关闭：关闭时蜂窝网络 / 热点下自动暂停预取
    var allowsCellularPrefetch: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.cellularPrefetchKey) == nil { return false }
            return UserDefaults.standard.bool(forKey: Self.cellularPrefetchKey)
        }
        set {
            guard newValue != allowsCellularPrefetch else { return }
            UserDefaults.standard.set(newValue, forKey: Self.cellularPrefetchKey)
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.settingsDidChangeNotification, object: nil)
            }
        }
    }

    /// 列表是否在帖子下方显示预取到的缩略图预览（默认开启）；关闭后保持纯文字简洁列表，预加载照常进行
    var showPreviewImages: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.previewImagesKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: Self.previewImagesKey)
        }
        set {
            guard newValue != showPreviewImages else { return }
            UserDefaults.standard.set(newValue, forKey: Self.previewImagesKey)
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.previewImagesDidChangeNotification, object: nil)
            }
        }
    }

    /// 当前是否适合预取：省电模式、低数据模式、未允许的计费网络下暂停
    var allowsPrefetchNow: Bool {
        guard isEnabled else { return false }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return false }
        if networkMonitor.isConstrained { return false }
        if networkMonitor.isExpensive && !allowsCellularPrefetch { return false }
        return true
    }

    /// 清理缓存后重置内存里的预取标记、缩略图与队列，并通知列表刷新
    func resetForCacheClear() {
        scheduler.async { [weak self] in
            guard let self = self else { return }
            self.pending.removeAll()
            self.scheduled.removeAll()
            self.stateLock.lock()
            self.prefetchedSnapshot.removeAll()
            self.thumbnailsSnapshot.removeAll()
            self.stateLock.unlock()
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.cacheClearedNotification, object: nil)
            }
        }
    }

    private init() {}

    /// 该帖是否已预取（本会话内成功预取过，用于列表显示闪电标记）
    func isPrefetched(tid: Int) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return prefetchedSnapshot.contains(tid)
    }

    /// 该帖已预取到的缩略图地址（没有则返回空数组）
    func thumbnailURLs(tid: Int) -> [URL] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return thumbnailsSnapshot[tid] ?? []
    }

    private func setThumbnails(_ urls: [URL], for tid: Int) {
        stateLock.lock()
        thumbnailsSnapshot[tid] = urls
        stateLock.unlock()
    }

    /// 清空待预取队列（关闭开关时调用；已经发出的请求跑完即止，不会再启动新任务）。
    func cancelPending() {
        scheduler.async { [weak self] in
            self?.pending.removeAll()
        }
    }

    /// 列表停止滚动时调用：按屏幕顺序把可见帖子加入预取队列（最多 8 条）。
    /// - Parameter onPrefetched: 某条帖子预取完成后的回调（主线程），用于刷新列表行上的闪电标记。
    func prefetch(visibleThreads threads: [ForumThread], onPrefetched: ((Int) -> Void)? = nil) {
        guard allowsPrefetchNow else { return }
        let targets = Array(threads.prefix(Self.maxVisibleThreads))
        guard !targets.isEmpty else { return }

        scheduler.async { [weak self] in
            guard let self = self else { return }
            if let handler = onPrefetched {
                self.onPrefetchedHandler = handler
            }
            for thread in targets {
                let tid = thread.tid
                if self.isPrefetched(tid: tid) || self.scheduled.contains(tid) { continue }
                // 已有有效缓存（例如刚打开过）直接计入已预取，不再重复请求；缩略图地址也从缓存详情里补上
                if let cached = CacheManager.shared.load(ThreadDetail.self, forKey: CacheManager.CacheKeys.threadDetail(tid: tid, page: 1)) {
                    let urls = Self.thumbnailURLs(from: cached)
                    if !urls.isEmpty {
                        self.setThumbnails(urls, for: tid)
                        self.prefetchThumbnailImages(urls)
                    }
                    self.markPrefetched(tid)
                    self.notifyPrefetched(tid)
                    continue
                }
                self.scheduled.insert(tid)
                self.pending.append(thread)
            }
            self.pump()
        }
    }

    // MARK: - Scheduler（只在 scheduler 队列调用）

    private func pump() {
        while runningCount < Self.maxConcurrentTasks, !pending.isEmpty {
            guard allowsPrefetchNow else {
                pending.removeAll()
                return
            }
            let thread = pending.removeFirst()
            runningCount += 1
            Task.detached(priority: .utility) { [weak self] in
                guard let self = self else { return }
                let ok = await self.prefetchOne(thread)
                self.scheduler.async {
                    self.runningCount -= 1
                    self.scheduled.remove(thread.tid)
                    if ok {
                        self.markPrefetched(thread.tid)
                        self.notifyPrefetched(thread.tid)
                    }
                    self.pump()
                }
            }
        }
    }

    private func prefetchOne(_ thread: ForumThread) async -> Bool {
        guard allowsPrefetchNow else { return false }
        do {
            let detail = try await NetworkManager.shared.prefetchThreadDetail(tid: thread.tid)
            let urls = Self.thumbnailURLs(from: detail)
            // 先登记缩略图地址，等图片真正下载进 SDWebImage 缓存后再通知列表刷新，行内图片可以直接出图
            setThumbnails(urls, for: thread.tid)
            if !urls.isEmpty, allowsPrefetchNow {
                await prefetchThumbnailImagesAndWait(urls)
            }
            return true
        } catch {
            print("[Prefetch] tid=\(thread.tid) failed: \(error.localizedDescription)")
            return false
        }
    }

    /// 只触发下载，不等待完成（缓存命中路径用）。
    private func prefetchThumbnailImages(_ urls: [URL]) {
        guard allowsPrefetchNow else { return }
        Task { @MainActor in
            SDWebImagePrefetcher.shared.prefetchURLs(urls, progress: nil, completed: nil)
        }
    }

    /// 预取缩略图并等到全部下载结束（无论成功失败），保证列表行刷新时图片已在内存缓存中。
    private func prefetchThumbnailImagesAndWait(_ urls: [URL]) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            Task { @MainActor in
                SDWebImagePrefetcher.shared.prefetchURLs(urls, progress: nil) { _, _ in
                    continuation.resume()
                }
            }
        }
    }

    private func markPrefetched(_ tid: Int) {
        stateLock.lock()
        prefetchedSnapshot.insert(tid)
        stateLock.unlock()
    }

    private func notifyPrefetched(_ tid: Int) {
        guard let handler = onPrefetchedHandler else { return }
        DispatchQueue.main.async {
            handler(tid)
        }
    }

    // MARK: - Thumbnails

    /// 取前 3 楼里的少量图片（优先缩略图地址），最多 maxThumbnailsPerThread 张。
    static func thumbnailURLs(from detail: ThreadDetail) -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        for post in detail.posts.prefix(3) {
            var candidates: [String] = []
            if let blocks = post.blocks, !blocks.isEmpty {
                candidates = BlockContentRenderer.imagePairs(from: blocks).map { pair in
                    pair.display.isEmpty ? pair.full : pair.display
                }
            }
            if candidates.isEmpty {
                candidates = post.images
            }
            for raw in candidates {
                if result.count >= maxThumbnailsPerThread { return result }
                var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if s.isEmpty { continue }
                if s.hasPrefix("//") { s = "https:" + s }
                if seen.contains(s) { continue }
                guard let url = URL(string: s), let scheme = url.scheme?.lowercased() else { continue }
                if scheme == "http" || scheme == "https" {
                    seen.insert(s)
                    result.append(url)
                }
            }
        }
        return result
    }
}

/// 监听当前网络是否计费（蜂窝/热点）或处于低数据模式。
final class PrefetchNetworkMonitor {

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.fourd4y.prefetch.network")
    private let lock = NSLock()
    private var _expensive = false
    private var _constrained = false

    var isExpensive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _expensive
    }

    var isConstrained: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _constrained
    }

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self = self else { return }
            self.lock.lock()
            self._expensive = path.isExpensive
            self._constrained = path.isConstrained
            self.lock.unlock()
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}
