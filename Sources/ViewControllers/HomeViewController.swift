import UIKit

/// 首页：展示当前版块（默认 Discovery）的帖子列表。
/// 顶部标题显示当前版块，点击下拉可切换到其他版块；左上角三横打开抽屉；右上角发帖 + 刷新。
class HomeViewController: UIViewController {

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let titleButton = UIButton(type: .system)
    private let filterBackdrop = UIControl()
    private let filterPanel = ThreadFilterPanelView()
    private var filter = ThreadListFilter()
    private var isFilterPanelVisible = false

    private var activeFid: Int = ForumSelectionManager.shared.activeFid
    private var allThreads: [ForumThread] = []
    /// 按设置过滤置顶帖/广告帖后的展示列表
    private var threads: [ForumThread] {
        allThreads.filter { ThreadListSettings.shared.shouldShow($0) }
    }
    private var currentPage = 1
    private var isLoading = false
    private var hasMore = true
    private var loadError: Error?
    /// 版块切换 / 刷新时自增，丢弃旧版块的在途响应
    private var generation = 0
    private var pendingPrefetchReload = Set<Int>()

    override func viewDidLoad() {
        super.viewDidLoad()
        installDrawerMenuButton()
        setupUI()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(selectionChanged),
            name: ForumSelectionManager.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(activeForumChanged),
            name: ForumSelectionManager.activeForumDidChangeNotification,
            object: nil
        )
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
        reloadForActiveForum()
        refreshForumCatalog()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupUI() {
        view.backgroundColor = Theme.background

        titleButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        titleButton.titleLabel?.adjustsFontSizeToFitWidth = true
        titleButton.titleLabel?.minimumScaleFactor = 0.8
        titleButton.setTitleColor(Theme.foreground, for: .normal)
        titleButton.tintColor = Theme.foreground
        // 点击标题改为展开筛选/排序面板（版块切换走左侧抽屉）
        titleButton.addTarget(self, action: #selector(titleButtonTapped), for: .touchUpInside)
        navigationItem.titleView = titleButton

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

        // rightBarButtonItems 第一个显示在最右侧：「发帖」最右，「刷新」在其左边
        navigationItem.rightBarButtonItems = [composeItem, refreshItem]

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

        // 点击顶部版块名展开的筛选/排序面板
        filterBackdrop.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        filterBackdrop.alpha = 0
        filterBackdrop.isHidden = true
        filterBackdrop.addTarget(self, action: #selector(filterBackdropTapped), for: .touchUpInside)
        view.addSubview(filterBackdrop)
        filterBackdrop.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            filterBackdrop.topAnchor.constraint(equalTo: view.topAnchor),
            filterBackdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            filterBackdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            filterBackdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        filterPanel.isHidden = true
        view.addSubview(filterPanel)
        filterPanel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            filterPanel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            filterPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            filterPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        filterPanel.onApply = { [weak self] newFilter in
            guard let self = self else { return }
            self.filter = newFilter
            self.closeFilterPanel()
            self.reloadForActiveForum()
        }
    }

    // MARK: - 标题 / 版块切换下拉

    private func updateTitleButton() {
        let manager = ForumSelectionManager.shared
        let fid = activeFid
        let name = manager.shortName(for: fid)
        let arrow = isFilterPanelVisible ? "▴" : "▾"
        titleButton.setTitle("\(name) \(arrow)", for: .normal)
        titleButton.menu = nil

        titleButton.sizeToFit()
        var width = titleButton.bounds.width
        let maxWidth = max(120, min(250, UIScreen.main.bounds.width - 170))
        if width > maxWidth { width = maxWidth }
        titleButton.frame = CGRect(x: 0, y: 0, width: width, height: 36)
    }

    // MARK: - 筛选 / 排序面板

    @objc private func titleButtonTapped() {
        if isFilterPanelVisible {
            closeFilterPanel()
        } else {
            showFilterPanel()
        }
    }

    private func showFilterPanel() {
        view.endEditing(true)
        let forum = ForumSelectionManager.shared.activeForum
        filterPanel.configure(forum: forum, filter: filter)
        filterBackdrop.isHidden = false
        filterPanel.isHidden = false
        filterPanel.alpha = 0
        filterBackdrop.alpha = 0
        view.layoutIfNeeded()
        let panelHeight = max(filterPanel.bounds.height, 1)
        filterPanel.transform = CGAffineTransform(translationX: 0, y: -panelHeight)
        isFilterPanelVisible = true
        updateTitleButton()
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
            self.filterPanel.transform = .identity
            self.filterPanel.alpha = 1
            self.filterBackdrop.alpha = 1
        }
    }

    private func closeFilterPanel() {
        guard isFilterPanelVisible else { return }
        isFilterPanelVisible = false
        updateTitleButton()
        let panelHeight = max(filterPanel.bounds.height, 1)
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseIn], animations: {
            self.filterPanel.transform = CGAffineTransform(translationX: 0, y: -panelHeight)
            self.filterPanel.alpha = 0
            self.filterBackdrop.alpha = 0
        }, completion: { _ in
            self.filterPanel.isHidden = true
            self.filterPanel.transform = .identity
            self.filterBackdrop.isHidden = true
        })
    }

    @objc private func filterBackdropTapped() {
        closeFilterPanel()
    }

    private func openForumPicker() {
        let picker = ForumPickerViewController()
        let nav = UINavigationController(rootViewController: picker)
        present(nav, animated: true)
    }

    private func refreshForumCatalog() {
        Task { [weak self] in
            if let forums = try? await NetworkManager.shared.fetchForumList() {
                ForumSelectionManager.shared.updateCatalog(forums)
                await MainActor.run {
                    self?.updateTitleButton()
                }
            }
        }
    }

    @objc private func selectionChanged() {
        // 侧栏列表变化：只需刷新标题下拉菜单
        updateTitleButton()
    }

    /// 当前打开版块变化（侧栏点版块 / 侧栏移除当前版块）
    @objc private func activeForumChanged() {
        let newFid = ForumSelectionManager.shared.activeFid
        if newFid != activeFid {
            filter = ThreadListFilter()
        }
        if isFilterPanelVisible {
            closeFilterPanel()
        }
        reloadForActiveForum()
    }

    private func reloadForActiveForum() {
        activeFid = ForumSelectionManager.shared.activeFid
        updateTitleButton()
        generation += 1
        isLoading = false
        allThreads = []
        currentPage = 1
        hasMore = true
        loadError = nil
        loadingIndicator.stopAnimating()
        tableView.refreshControl?.endRefreshing()
        tableView.setContentOffset(.zero, animated: false)
        tableView.reloadData()
        updateEmptyState()
        loadNextPage()
    }

    // MARK: - 单版块分页加载

    private func loadNextPage() {
        guard !isLoading, hasMore else { return }
        let fid = activeFid
        let page = currentPage
        let gen = generation
        let currentFilter = filter
        isLoading = true
        loadError = nil
        if threads.isEmpty {
            loadingIndicator.startAnimating()
        }

        Task { [weak self] in
            do {
                let list = try await NetworkManager.shared.fetchThreadList(
                    fid: fid,
                    page: page,
                    filter: currentFilter.contentFilter,
                    orderby: currentFilter.sort.orderby,
                    typeid: currentFilter.typeid,
                    dateline: currentFilter.timeRange.seconds,
                    ascdesc: currentFilter.ascending ? "asc" : "desc"
                )
                await MainActor.run {
                    guard let self = self, gen == self.generation, fid == self.activeFid else { return }
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.tableView.refreshControl?.endRefreshing()
                    let name = ForumSelectionManager.shared.shortName(for: fid)
                    if list.isEmpty {
                        self.hasMore = false
                    } else {
                        self.currentPage = page + 1
                        for item in list {
                            var thread = item
                            thread.forumName = name
                            if !self.allThreads.contains(where: { $0.tid == thread.tid }) {
                                self.allThreads.append(thread)
                            }
                        }
                        self.hasMore = true
                    }
                    self.loadError = nil
                    self.updateEmptyState()
                    self.tableView.reloadData()
                    DispatchQueue.main.async { self.prefetchVisibleThreads() }
                }
            } catch {
                await MainActor.run {
                    guard let self = self, gen == self.generation, fid == self.activeFid else { return }
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.tableView.refreshControl?.endRefreshing()
                    self.loadError = error
                    // 首页失败停下等下拉重试；翻页失败允许后续滚动重试
                    if self.threads.isEmpty { self.hasMore = false }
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

    @objc private func refreshThreads() {
        reloadForActiveForum()
        refreshForumCatalog()
    }

    @objc private func refreshButtonTapped() {
        if tableView.numberOfRows(inSection: 0) > 0 {
            tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: true)
        }
        reloadForActiveForum()
    }

    // MARK: - 帖子预加载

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

    private func scrollDidSettle() {
        prefetchVisibleThreads()
        guard !pendingPrefetchReload.isEmpty else { return }
        let pending = pendingPrefetchReload
        pendingPrefetchReload.removeAll()
        for tid in pending {
            reloadRowIfVisible(tid: tid)
        }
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

    // MARK: - 发帖

    @objc private func createNewThread() {
        guard LoginManager.shared.isLoggedIn else {
            showLoginAlert()
            return
        }
        openNewThread(fid: activeFid)
    }

    private func openNewThread(fid: Int) {
        let newThreadVC = NewThreadViewController(fid: fid)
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
        let navController = UINavigationController(rootViewController: loginVC)
        present(navController, animated: true)
    }
}

extension HomeViewController: UITableViewDataSource, UITableViewDelegate {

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
        let detailVC = ThreadDetailViewController(thread: thread, initialPage: page)
        navigationController?.pushViewController(detailVC, animated: true)
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let thread = threads[indexPath.row]
        openThread(thread, page: 1)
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
        if offsetY > contentHeight - height - 200 && !isLoading && hasMore && !threads.isEmpty {
            loadNextPage()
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

extension HomeViewController: NewThreadViewControllerDelegate {
    func newThreadViewControllerDidPost(_ controller: NewThreadViewController) {
        reloadForActiveForum()
    }
}
