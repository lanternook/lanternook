import UIKit

class ThreadListViewController: UIViewController {

    private let forum: Forum
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private var allThreads: [ForumThread] = []
    /// 按设置过滤置顶帖/广告帖后的展示列表
    private var threads: [ForumThread] {
        allThreads.filter { ThreadListSettings.shared.shouldShow($0) }
    }
    private var currentPage = 1
    private var totalPages = 1
    private var isLoading = false
    private var loadError: Error?
    /// 预取完成时用户正在拖动/减速，暂时不能 reload，记下来等滚动停下再刷新对应行
    private var pendingPrefetchReload = Set<Int>()

    init(forum: Forum) {
        self.forum = forum
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        loadThreads()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(previewImagesSettingChanged),
            name: PrefetchManager.previewImagesDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(prefetchSettingsChanged),
            name: PrefetchManager.settingsDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(prefetchCacheCleared),
            name: PrefetchManager.cacheClearedNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(threadListSettingsChanged),
            name: ThreadListSettings.didChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func threadListSettingsChanged() {
        guard isViewLoaded else { return }
        updateEmptyState()
        tableView.reloadData()
        DispatchQueue.main.async { [weak self] in
            self?.prefetchVisibleThreads()
        }
    }

    @objc private func previewImagesSettingChanged() {
        guard isViewLoaded else { return }
        // 切换「显示预览图」后立即重排可见行：开→显示缩略图，关→恢复纯文字简洁行
        let paths = tableView.indexPathsForVisibleRows ?? []
        guard !paths.isEmpty else { return }
        UIView.performWithoutAnimation {
            tableView.reloadRows(at: paths, with: .none)
        }
    }

    @objc private func prefetchSettingsChanged() {
        guard isViewLoaded else { return }
        prefetchVisibleThreads()
    }

    @objc private func prefetchCacheCleared() {
        guard isViewLoaded else { return }
        let paths = tableView.indexPathsForVisibleRows ?? []
        guard !paths.isEmpty else { return }
        UIView.performWithoutAnimation {
            tableView.reloadRows(at: paths, with: .none)
        }
    }

    private func setupUI() {
        title = forum.displayName
        view.backgroundColor = Theme.background

        // Configure navigation bar appearance
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = Theme.card
        appearance.titleTextAttributes = [.foregroundColor: Theme.foreground]
        appearance.largeTitleTextAttributes = [.foregroundColor: Theme.foreground]
        navigationController?.navigationBar.standardAppearance = appearance
        navigationController?.navigationBar.scrollEdgeAppearance = appearance

        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(ThreadCell.self, forCellReuseIdentifier: ThreadCell.identifier)
        tableView.separatorStyle = .none
        tableView.backgroundColor = Theme.background
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 78
        view.addSubview(tableView)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        let refreshControl = UIRefreshControl()
        refreshControl.tintColor = Theme.primary
        refreshControl.addTarget(self, action: #selector(refreshThreads), for: .valueChanged)
        tableView.refreshControl = refreshControl

        let composeItem = UIBarButtonItem(
            title: "发帖",
            style: .plain,
            target: self,
            action: #selector(createNewThread)
        )
        composeItem.tintColor = Theme.primary

        let refreshItem = UIBarButtonItem(
            image: UIImage(systemName: "arrow.clockwise"),
            style: .plain,
            target: self,
            action: #selector(refreshButtonTapped)
        )
        refreshItem.tintColor = Theme.primary
        refreshItem.accessibilityLabel = "刷新"

        // rightBarButtonItems 第一个显示在最右侧：「发帖」在最右，「刷新」在其左边
        navigationItem.rightBarButtonItems = [composeItem, refreshItem]

        emptyLabel.text = "暂无帖子\n下拉刷新获取最新内容"
        emptyLabel.textAlignment = .center
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.font = .systemFont(ofSize: 15)
        emptyLabel.numberOfLines = 0
        emptyLabel.isHidden = true
        view.addSubview(emptyLabel)

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 40),
            emptyLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -40)
        ])

        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.color = Theme.primary
        view.addSubview(loadingIndicator)

        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    private func loadThreads() {
        guard !isLoading else { return }
        isLoading = true
        loadError = nil

        if currentPage == 1 && threads.isEmpty {
            loadingIndicator.startAnimating()
        }

        Task {
            do {
                let fetchedThreads = try await NetworkManager.shared.fetchThreadList(fid: forum.fid, page: currentPage)
                await MainActor.run {
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl?.endRefreshing()

                    if self.currentPage == 1 {
                        self.allThreads = fetchedThreads
                    } else {
                        self.allThreads.append(contentsOf: fetchedThreads)
                    }

                    self.updateEmptyState()
                    self.tableView.reloadData()
                    // 首屏/翻页数据落地后，等 cell 布局完成再预加载屏内帖子
                    DispatchQueue.main.async {
                        self.prefetchVisibleThreads()
                    }
                }
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl?.endRefreshing()
                    self.loadError = error
                    self.updateEmptyState()
                    self.tableView.reloadData()
                }
            }
        }
    }

    private func updateEmptyState() {
        if threads.isEmpty {
            if let error = loadError {
                emptyLabel.text = "加载失败\n\(error.localizedDescription)\n\n下拉重试"
            } else {
                emptyLabel.text = "暂无帖子\n下拉刷新获取最新内容"
            }
            emptyLabel.isHidden = false
        } else {
            emptyLabel.isHidden = true
        }
    }

    private func loadLocalThreads() {
        updateEmptyState()
        tableView.reloadData()
    }

    @objc private func refreshThreads() {
        guard !isLoading else {
            refreshControl?.endRefreshing()
            return
        }
        currentPage = 1
        loadThreads()
    }

    @objc private func refreshButtonTapped() {
        // 回到列表顶部并重新拉取第一页
        if tableView.numberOfRows(inSection: 0) > 0 {
            tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: true)
        }
        refreshThreads()
    }

    // MARK: - 帖子预加载

    /// 把当前屏内可见的帖子（最多 8 条）交给 PrefetchManager 后台预读首楼，
    /// 预取完成后给对应行亮起闪电标记。
    private func prefetchVisibleThreads() {
        let paths = (tableView.indexPathsForVisibleRows ?? []).sorted()
        guard !paths.isEmpty else { return }
        let visible = paths.compactMap { indexPath -> ForumThread? in
            guard indexPath.row >= 0, indexPath.row < threads.count else { return nil }
            return threads[indexPath.row]
        }
        guard !visible.isEmpty else { return }
        PrefetchManager.shared.prefetch(visibleThreads: visible) { [weak self] tid in
            self?.handlePrefetched(tid)
        }
    }

    /// 某条帖子预取完成（含缩略图）后刷新对应行：亮起闪电标记并显示缩略图预览
    private func handlePrefetched(_ tid: Int) {
        guard !tableView.isDragging, !tableView.isDecelerating else {
            pendingPrefetchReload.insert(tid)
            return
        }
        reloadRowIfVisible(tid: tid)
    }

    private func reloadRowIfVisible(tid: Int) {
        guard let row = threads.firstIndex(where: { $0.tid == tid }) else { return }
        let indexPath = IndexPath(row: row, section: 0)
        guard tableView.indexPathsForVisibleRows?.contains(indexPath) == true else { return }
        UIView.performWithoutAnimation {
            tableView.reloadRows(at: [indexPath], with: .none)
        }
    }

    /// 滚动停下后：继续给屏内帖子排预取，并补刷新之前被推迟的已预取行
    private func scrollDidSettle() {
        prefetchVisibleThreads()
        guard !pendingPrefetchReload.isEmpty else { return }
        let pending = pendingPrefetchReload
        pendingPrefetchReload.removeAll()
        for tid in pending {
            reloadRowIfVisible(tid: tid)
        }
    }

    @objc private func createNewThread() {
        guard LoginManager.shared.isLoggedIn else {
            showLoginAlert()
            return
        }

        let newThreadVC = NewThreadViewController(fid: forum.fid)
        newThreadVC.delegate = self
        let navController = UINavigationController(rootViewController: newThreadVC)
        present(navController, animated: true)
    }

    private func showLoginAlert() {
        let alert = UIAlertController(
            title: "需要登录",
            message: "请先登录后再进行操作",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "登录", style: .default) { [weak self] _ in
            self?.showLogin()
        })
        present(alert, animated: true)
    }

    private func showLogin() {
        let loginVC = LoginViewController()
        loginVC.delegate = self
        let navController = UINavigationController(rootViewController: loginVC)
        present(navController, animated: true)
    }

    private var refreshControl: UIRefreshControl? {
        return tableView.refreshControl
    }
}

extension ThreadListViewController: UITableViewDataSource, UITableViewDelegate {

    func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return threads.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: ThreadCell.identifier, for: indexPath) as? ThreadCell else {
            return UITableViewCell()
        }

        let thread = threads[indexPath.row]
        cell.configure(with: thread)
        cell.onPageBadgeTapped = { [weak self] tapped in
            self?.showPageJump(for: tapped)
        }
        return cell
    }

    /// 多页帖：点列表行的「N页」徽标，输入页码后直接进入该页
    private func showPageJump(for thread: ForumThread) {
        let pageCount = thread.pageCount
        guard pageCount > 1 else { return }
        let alert = UIAlertController(
            title: "跳转到指定页",
            message: "《\(thread.displayTitle)》共 \(pageCount) 页",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.keyboardType = .numberPad
            field.placeholder = "输入页码（1-\(pageCount)）"
            field.text = "1"
            field.textAlignment = .center
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "末页", style: .default) { [weak self] _ in
            self?.openThread(thread, page: pageCount)
        })
        alert.addAction(UIAlertAction(title: "跳转", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let text = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let page = Int(text), page >= 1, page <= pageCount else {
                DispatchQueue.main.async {
                    let invalid = UIAlertController(title: "页码无效", message: "请输入 1 到 \(pageCount) 之间的页码", preferredStyle: .alert)
                    invalid.addAction(UIAlertAction(title: "确定", style: .default))
                    self.present(invalid, animated: true)
                }
                return
            }
            self.openThread(thread, page: page)
        })
        present(alert, animated: true)
    }

    private func openThread(_ thread: ForumThread, page: Int) {
        ReadTracker.shared.markAsRead(tid: thread.tid)
        if let row = threads.firstIndex(where: { $0.tid == thread.tid }) {
            tableView.reloadRows(at: [IndexPath(row: row, section: 0)], with: .none)
        }
        var stamped = thread
        if stamped.forumName == nil { stamped.forumName = forum.name }
        let detailVC = ThreadDetailViewController(thread: stamped, initialPage: page)
        navigationController?.pushViewController(detailVC, animated: true)
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        let thread = threads[indexPath.row]
        ReadTracker.shared.markAsRead(tid: thread.tid)
        tableView.reloadRows(at: [indexPath], with: .none)

        var stamped = thread
        if stamped.forumName == nil { stamped.forumName = forum.name }
        let detailVC = ThreadDetailViewController(thread: stamped)
        navigationController?.pushViewController(detailVC, animated: true)
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        return UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
        return 78
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offsetY = scrollView.contentOffset.y
        let contentHeight = scrollView.contentSize.height
        let height = scrollView.frame.size.height

        if offsetY > contentHeight - height - 100 && !isLoading && currentPage < totalPages {
            currentPage += 1
            loadThreads()
        }

    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        scrollDidSettle()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            scrollDidSettle()
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        scrollDidSettle()
    }
}

extension ThreadListViewController: NewThreadViewControllerDelegate {
    func newThreadViewControllerDidPost(_ controller: NewThreadViewController) {
        refreshThreads()
    }
}

extension ThreadListViewController: LoginViewControllerDelegate {
    func loginViewControllerDidLogin(_ controller: LoginViewController) {
        navigationItem.rightBarButtonItem?.isEnabled = true
    }

    func loginViewControllerDidLoginWithForumData(_ controller: LoginViewController, forums: [Forum]) {
        navigationItem.rightBarButtonItem?.isEnabled = true
    }

    func loginViewControllerDidCancel(_ controller: LoginViewController) {
    }
}
