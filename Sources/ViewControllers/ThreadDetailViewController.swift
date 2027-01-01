import UIKit
import SafariServices

class ThreadDetailViewController: UIViewController {

    private let thread: ForumThread
    /// 从列表「N页」直接进入时指定的起始页
    private let initialPage: Int
    /// 从帖子消息/我的回复进入时要定位并高亮的目标楼层 pid
    private let targetPid: Int?
    private let tableView = UITableView(frame: .zero, style: .plain)
    private var posts: [ForumPost] = []
    /// 树形展示顺序：回复楼层挂到被回复的楼层下面（见 ThreadDisplayBuilder）
    private var displayItems: [ThreadDisplayItem] = []
    private var currentPage = 1
    private var totalPages = 1
    private var isLoading = false
    private var formhash: String?
    private var favoriteButton: UIBarButtonItem?
    /// 楼层实际高度缓存，key = pid。让 estimatedHeight 精确，消除滚动条跳动与反复 layout
    private var heightCache: [Int: CGFloat] = [:]
    /// 回复成功后待定位的新楼层 pid：加载完成后滚动到该楼层，不在当前页则继续翻到新回复所在页
    private var pendingScrollPid: Int?
    /// 定位成功后需要高亮的目标楼层 pid（从帖子消息/我的回复跳转时设置）
    private var pendingHighlightPid: Int?
    /// 当前正在高亮的楼层 pid（短暂高亮后自动清除）
    private var highlightedPid: Int?
    private let highlightDuration: TimeInterval = 3.0

    /// 每次发起加载自增，用来丢弃被新请求取代的旧响应（跳页/刷新/上拉加载并发时防串页）
    private var loadGeneration = 0
    private var loadTask: Task<Void, Never>?
    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    // 多页帖底部悬浮翻页条：[上一页] 3 / 12 页 (loading) [下一页]，点中间页码弹出跳页输入框
    private let pagingBar = UIView()
    private let prevPageButton = UIButton(type: .system)
    private let pageJumpButton = UIButton(type: .system)
    private let nextPageButton = UIButton(type: .system)
    private let pageSpinner = UIActivityIndicatorView(style: .medium)

    init(thread: ForumThread, initialPage: Int = 1, targetPid: Int? = nil) {
        self.thread = thread
        self.initialPage = max(1, initialPage)
        if let pid = targetPid, pid > 0 {
            self.targetPid = pid
        } else {
            self.targetPid = nil
        }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        if let pid = targetPid {
            // 从帖子消息/我的回复点进来：直接通过 redirect.php?goto=findpost 定位到目标页并高亮该楼层
            pendingScrollPid = pid
            pendingHighlightPid = pid
            loadPage(1, mode: .replace, scrollToTop: false, useCache: false, targetPid: pid)
        } else {
            loadPage(initialPage, mode: .replace, scrollToTop: false)
        }
        loadFormhash()
        refreshFavoriteStatus()

        // Mark thread as read
        ReadTracker.shared.markAsRead(tid: thread.tid)
        // 记录到侧栏「历史」
        RecentThreadsManager.shared.record(thread: thread, forumName: thread.forumName)

        // 阅读设置（字体/行距）变化时刷新：高度会随之改变，需清掉高度缓存再 reload
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(readingSettingsChanged),
            name: ReadingSettings.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(favoriteChanged),
            name: FavoriteManager.didChangeNotification,
            object: nil
        )
    }

    @objc private func favoriteChanged() {
        updateFavoriteButton()
    }

    @objc private func readingSettingsChanged() {
        heightCache.removeAll()
        tableView.reloadData()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupUI() {
        title = thread.displayTitle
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
        tableView.register(PostCell.self, forCellReuseIdentifier: PostCell.identifier)
        tableView.separatorStyle = .none
        tableView.backgroundColor = Theme.background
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
        refreshControl.addTarget(self, action: #selector(refreshPosts), for: .valueChanged)
        tableView.refreshControl = refreshControl

        // 帖子内容区手势：左滑返回帖子列表，右滑翻到下一页
        let swipeLeft = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeLeft(_:)))
        swipeLeft.direction = .left
        swipeLeft.delegate = self
        swipeLeft.cancelsTouchesInView = false
        tableView.addGestureRecognizer(swipeLeft)

        let swipeRight = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeRight(_:)))
        swipeRight.direction = .right
        swipeRight.delegate = self
        swipeRight.cancelsTouchesInView = false
        tableView.addGestureRecognizer(swipeRight)

        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.color = Theme.primary
        view.addSubview(loadingIndicator)
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])

        setupPagingBar()

        let replyButton = UIButton(type: .system)
        replyButton.setTitle("回复", for: .normal)
        replyButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        replyButton.tintColor = Theme.primary
        replyButton.addTarget(self, action: #selector(showReply), for: .touchUpInside)

        favoriteButton = UIBarButtonItem(
            image: UIImage(systemName: "star"),
            style: .plain,
            target: self,
            action: #selector(toggleFavorite)
        )
        favoriteButton?.tintColor = Theme.primary

        // 快速跳到最新回复（服务端最后一页的最后一条回复）
        let latestButton = UIBarButtonItem(
            image: UIImage(systemName: "arrow.down.to.line"),
            style: .plain,
            target: self,
            action: #selector(jumpToLatestReply)
        )
        latestButton.tintColor = Theme.primary
        latestButton.accessibilityLabel = "最新回复"

        // rightBarButtonItems 数组的第一个显示在最右侧
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(customView: replyButton),
            latestButton,
            favoriteButton
        ].compactMap { $0 }

        updateFavoriteButton()
    }

    // MARK: - 多页帖翻页条

    private func setupPagingBar() {
        pagingBar.backgroundColor = Theme.card
        pagingBar.layer.cornerRadius = 20
        pagingBar.layer.shadowColor = UIColor.black.cgColor
        pagingBar.layer.shadowOpacity = 0.16
        pagingBar.layer.shadowRadius = 8
        pagingBar.layer.shadowOffset = CGSize(width: 0, height: 2)
        Theme.applyBorder(pagingBar, width: 1.0 / UIScreen.main.scale)
        pagingBar.isHidden = true

        let chevronConfig = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        prevPageButton.setImage(UIImage(systemName: "chevron.up", withConfiguration: chevronConfig), for: .normal)
        prevPageButton.tintColor = Theme.primary
        prevPageButton.accessibilityLabel = "上一页"
        prevPageButton.addTarget(self, action: #selector(prevPageTapped), for: .touchUpInside)

        nextPageButton.setImage(UIImage(systemName: "chevron.down", withConfiguration: chevronConfig), for: .normal)
        nextPageButton.tintColor = Theme.primary
        nextPageButton.accessibilityLabel = "下一页"
        nextPageButton.addTarget(self, action: #selector(nextPageTapped), for: .touchUpInside)

        pageJumpButton.titleLabel?.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        pageJumpButton.setTitleColor(Theme.primary, for: .normal)
        pageJumpButton.setTitleColor(Theme.secondaryText, for: .disabled)
        pageJumpButton.addTarget(self, action: #selector(pageJumpTapped), for: .touchUpInside)
        pageJumpButton.accessibilityLabel = "跳转到指定页"

        pageSpinner.color = Theme.secondaryText
        pageSpinner.hidesWhenStopped = true
        pageSpinner.transform = CGAffineTransform(scaleX: 0.75, y: 0.75)

        let stack = UIStackView(arrangedSubviews: [prevPageButton, pageJumpButton, pageSpinner, nextPageButton])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        pagingBar.addSubview(stack)
        view.addSubview(pagingBar)

        pagingBar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pagingBar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            pagingBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            pagingBar.heightAnchor.constraint(equalToConstant: 40),
            stack.leadingAnchor.constraint(equalTo: pagingBar.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: pagingBar.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: pagingBar.topAnchor),
            stack.bottomAnchor.constraint(equalTo: pagingBar.bottomAnchor),
            prevPageButton.widthAnchor.constraint(equalToConstant: 30),
            nextPageButton.widthAnchor.constraint(equalToConstant: 30),
            pageJumpButton.heightAnchor.constraint(equalToConstant: 40)
        ])
    }

    private func updatePagingBar() {
        let isMultiPage = totalPages > 1
        pagingBar.isHidden = !isMultiPage

        // 有翻页条时给列表底部留出空间，避免最后几楼被悬浮条挡住
        let bottomInset: CGFloat = isMultiPage ? 60 : 0
        if tableView.contentInset.bottom != bottomInset {
            tableView.contentInset.bottom = bottomInset
            tableView.scrollIndicatorInsets.bottom = bottomInset
        }

        guard isMultiPage else {
            pageSpinner.stopAnimating()
            return
        }

        pageJumpButton.setTitle("\(currentPage) / \(totalPages) 页", for: .normal)
        let canPrev = !isLoading && currentPage > 1
        let canNext = !isLoading && currentPage < totalPages
        prevPageButton.isEnabled = canPrev
        nextPageButton.isEnabled = canNext
        prevPageButton.alpha = canPrev ? 1 : 0.3
        nextPageButton.alpha = canNext ? 1 : 0.3
        pageJumpButton.isEnabled = !isLoading
        if isLoading {
            pageSpinner.startAnimating()
        } else {
            pageSpinner.stopAnimating()
        }
    }

    private func updateFavoriteButton() {
        let favorited = FavoriteManager.shared.isFavorited(tid: thread.tid)
        favoriteButton?.image = UIImage(systemName: favorited ? "star.fill" : "star")
    }

    /// 打开帖子时同步服务端收藏状态，保证论坛里已有的收藏在 App 中也能正确显示
    private func refreshFavoriteStatus() {
        guard LoginManager.shared.isLoggedIn else { return }
        Task { [weak self] in
            _ = try? await FavoriteManager.shared.refreshFromServer()
            await MainActor.run {
                self?.updateFavoriteButton()
            }
        }
    }

    @objc private func toggleFavorite() {
        guard LoginManager.shared.isLoggedIn else {
            showLoginAlert()
            return
        }
        favoriteButton?.isEnabled = false
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let nowFavorited = try await FavoriteManager.shared.toggle(self.thread)
                await MainActor.run {
                    self.favoriteButton?.isEnabled = true
                    self.updateFavoriteButton()
                    self.showToast(nowFavorited ? "已收藏" : "已取消收藏")
                }
            } catch {
                await MainActor.run {
                    self.favoriteButton?.isEnabled = true
                    self.updateFavoriteButton()
                    self.showAlert(title: "收藏操作失败", message: error.localizedDescription)
                }
            }
        }
    }

    private func showToast(_ message: String) {
        let toast = UILabel()
        toast.text = message
        toast.textColor = .white
        toast.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        toast.font = .systemFont(ofSize: 14)
        toast.textAlignment = .center
        toast.layer.cornerRadius = 18
        toast.clipsToBounds = true
        toast.alpha = 0
        toast.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toast)
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -80),
            toast.heightAnchor.constraint(equalToConstant: 36),
            toast.widthAnchor.constraint(greaterThanOrEqualToConstant: 120)
        ])
        toast.layoutIfNeeded()
        toast.frame = toast.frame.insetBy(dx: -16, dy: 0)
        UIView.animate(withDuration: 0.25, animations: { toast.alpha = 1 }) { _ in
            UIView.animate(withDuration: 0.25, delay: 1.2, options: [], animations: { toast.alpha = 0 }) { _ in
                toast.removeFromSuperview()
            }
        }
    }

    private enum PageLoadMode {
        case replace
        case append
    }

    private func loadPage(_ page: Int, mode: PageLoadMode, scrollToTop: Bool, useCache: Bool = true, targetPid: Int? = nil) {
        let targetPage = max(page, 1)
        loadGeneration += 1
        let generation = loadGeneration
        loadTask?.cancel()
        isLoading = true
        if posts.isEmpty {
            loadingIndicator.startAnimating()
        }
        updatePagingBar()

        print("[ThreadDetail] Loading tid=\(thread.tid) page=\(targetPage) mode=\(mode) targetPid=\(targetPid ?? 0)")

        loadTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let detail: ThreadDetail
                if let pid = targetPid {
                    detail = try await NetworkManager.shared.fetchThreadDetailByPid(pid: pid, tid: self.thread.tid)
                } else {
                    detail = try await NetworkManager.shared.fetchThreadDetail(tid: self.thread.tid, page: targetPage, useCache: useCache)
                }
                await MainActor.run {
                    guard self.loadGeneration == generation else { return }
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl?.endRefreshing()

                    // 兜底解析器在部分页面读不到当前页码会返回 1，这里以请求页为准
                    var resolvedPage = detail.currentPage > 0 ? detail.currentPage : targetPage
                    if targetPid == nil && targetPage > 1 && resolvedPage == 1 && detail.totalPages >= targetPage {
                        resolvedPage = targetPage
                    }
                    self.currentPage = resolvedPage
                    self.totalPages = max(detail.totalPages, resolvedPage)

                    switch mode {
                    case .replace:
                        self.posts = detail.posts
                        self.displayItems = ThreadDisplayBuilder.build(from: self.posts)
                        self.heightCache.removeAll()
                        self.tableView.reloadData()
                        if scrollToTop {
                            self.tableView.setContentOffset(CGPoint(x: 0, y: -self.tableView.adjustedContentInset.top), animated: false)
                        }
                        self.scrollToPendingReplyIfNeeded()
                    case .append:
                        self.posts.append(contentsOf: detail.posts)
                        self.displayItems = ThreadDisplayBuilder.build(from: self.posts)
                        self.tableView.reloadData()
                    }

                    self.title = detail.title.isEmpty ? self.thread.displayTitle : detail.title
                    self.updatePagingBar()
                }
            } catch {
                await MainActor.run {
                    guard self.loadGeneration == generation else { return }
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl?.endRefreshing()
                    self.updatePagingBar()
                    self.showErrorAlert(message: error.localizedDescription)
                }
            }
        }
    }

    /// 快速跳到最新回复：通过 redirect.php?goto=lastpost 拿到服务端最后一页并滚到最底，短暂高亮最后一条回复。
    @objc private func jumpToLatestReply() {
        guard !isLoading else { return }
        loadGeneration += 1
        let generation = loadGeneration
        loadTask?.cancel()
        isLoading = true
        loadingIndicator.startAnimating()
        updatePagingBar()

        loadTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let detail = try await NetworkManager.shared.fetchThreadLastPost(tid: self.thread.tid)
                await MainActor.run {
                    guard self.loadGeneration == generation else { return }
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.posts = detail.posts
                    self.displayItems = ThreadDisplayBuilder.build(from: self.posts)
                    self.currentPage = max(detail.currentPage, 1)
                    self.totalPages = max(detail.totalPages, self.currentPage)
                    self.heightCache.removeAll()
                    self.pendingScrollPid = nil
                    self.pendingHighlightPid = nil
                    let lastPid = self.displayItems.last?.post.pid ?? 0
                    if lastPid > 0 {
                        self.highlightedPid = lastPid
                    } else {
                        self.highlightedPid = nil
                    }
                    self.tableView.reloadData()
                    self.title = detail.title.isEmpty ? self.thread.displayTitle : detail.title
                    self.updatePagingBar()
                    if lastPid > 0 {
                        self.scheduleClearHighlight(pid: lastPid)
                    }
                    self.scrollToBottomRow(animated: true)
                }
            } catch {
                await MainActor.run {
                    guard self.loadGeneration == generation else { return }
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.updatePagingBar()
                    self.showErrorAlert(message: error.localizedDescription)
                }
            }
        }
    }

    private func scrollToBottomRow(animated: Bool) {
        guard !displayItems.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self, !self.displayItems.isEmpty else { return }
            let lastRow = self.displayItems.count - 1
            self.tableView.scrollToRow(at: IndexPath(row: lastRow, section: 0), at: .bottom, animated: animated)
        }
    }

    private func scheduleClearHighlight(pid: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + highlightDuration) { [weak self] in
            guard let self = self, self.highlightedPid == pid else { return }
            self.highlightedPid = nil
            if let row = self.displayItems.firstIndex(where: { $0.post.pid == pid }) {
                self.tableView.reloadRows(at: [IndexPath(row: row, section: 0)], with: .none)
            }
        }
    }

    /// 跳转到指定页（页码越界自动夹到 1...totalPages），用目标页内容替换当前列表并回到顶部
    private func jumpToPage(_ page: Int) {
        let target = min(max(page, 1), max(totalPages, 1))
        loadPage(target, mode: .replace, scrollToTop: true)
    }

    @objc private func prevPageTapped() {
        guard !isLoading, currentPage > 1 else { return }
        jumpToPage(currentPage - 1)
    }

    @objc private func nextPageTapped() {
        guard !isLoading, currentPage < totalPages else { return }
        jumpToPage(currentPage + 1)
    }

    // MARK: - 左右滑动手势

    @objc private func handleSwipeLeft(_ gesture: UISwipeGestureRecognizer) {
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleSwipeRight(_ gesture: UISwipeGestureRecognizer) {
        guard !isLoading else { return }
        guard currentPage < totalPages else {
            showToast("已是最后一页")
            return
        }
        jumpToPage(currentPage + 1)
    }

    /// 回复刷新/跨楼跳转后定位到目标楼层；如果当前页没有且还有后续页，继续加载下一页
    private func scrollToPendingReplyIfNeeded() {
        guard let pid = pendingScrollPid else { return }
        if let row = displayItems.firstIndex(where: { $0.post.pid == pid }) {
            pendingScrollPid = nil
            let shouldHighlight = pendingHighlightPid == pid
            pendingHighlightPid = nil
            if shouldHighlight {
                highlightedPid = pid
                tableView.reloadRows(at: [IndexPath(row: row, section: 0)], with: .none)
                scheduleClearHighlight(pid: pid)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self = self,
                      let targetRow = self.displayItems.firstIndex(where: { $0.post.pid == pid }) else { return }
                self.tableView.scrollToRow(at: IndexPath(row: targetRow, section: 0), at: .middle, animated: true)
            }
        } else if currentPage < totalPages {
            loadPage(currentPage + 1, mode: .replace, scrollToTop: false, useCache: false)
        } else {
            pendingScrollPid = nil
            pendingHighlightPid = nil
        }
    }

    @objc private func pageJumpTapped() {
        guard totalPages > 1, !isLoading else { return }
        let alert = UIAlertController(
            title: "跳转到指定页",
            message: "共 \(totalPages) 页，当前第 \(currentPage) 页",
            preferredStyle: .alert
        )
        alert.addTextField { [weak self] field in
            field.keyboardType = .numberPad
            field.placeholder = "输入页码（1-\(self?.totalPages ?? 1)）"
            field.text = "\(self?.currentPage ?? 1)"
            field.textAlignment = .center
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "跳转", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let text = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let page = Int(text), page >= 1, page <= self.totalPages else {
                DispatchQueue.main.async {
                    self.showAlert(title: "页码无效", message: "请输入 1 到 \(self.totalPages) 之间的页码")
                }
                return
            }
            self.jumpToPage(page)
        })
        present(alert, animated: true)
    }

    private func loadFormhash() {
        Task {
            do {
                let loginData = try await NetworkManager.shared.fetchLoginPage()
                await MainActor.run {
                    self.formhash = loginData.formhash
                }
            } catch {
                // Ignore formhash fetch error
            }
        }
    }

    @objc private func refreshPosts() {
        // 下拉刷新重新拉取当前所在页，不跳回第一页；绕过本地缓存确保拿到最新回复
        loadPage(currentPage, mode: .replace, scrollToTop: false, useCache: false)
    }

    @objc private func showReply() {
        guard LoginManager.shared.isLoggedIn else {
            showLoginAlert()
            return
        }

        let replyVC = ReplyViewController(tid: thread.tid)
        replyVC.delegate = self
        let navController = UINavigationController(rootViewController: replyVC)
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

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "确定", style: .default))
        present(alert, animated: true)
    }

    private func showErrorAlert(message: String) {
        let alert = UIAlertController(title: "加载失败", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "确定", style: .default))
        present(alert, animated: true)
    }

    private var refreshControl: UIRefreshControl? {
        return tableView.refreshControl
    }
}

extension ThreadDetailViewController: UITableViewDataSource, UITableViewDelegate {

    func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return displayItems.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: PostCell.identifier, for: indexPath) as? PostCell else {
            return UITableViewCell()
        }

        let item = displayItems[indexPath.row]
        let isHighlighted = (highlightedPid ?? -1) == item.post.pid
        cell.configure(
            with: item.post,
            reply: item.reply,
            replyCount: item.replyCount,
            highlighted: isHighlighted
        )
        cell.delegate = self
        return cell
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        return UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
        guard indexPath.row < displayItems.count else { return 200 }
        return heightCache[displayItems[indexPath.row].post.pid] ?? 200
    }

    func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard indexPath.row < displayItems.count else { return }
        heightCache[displayItems[indexPath.row].post.pid] = cell.frame.height
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offsetY = scrollView.contentOffset.y
        let contentHeight = scrollView.contentSize.height
        let height = scrollView.frame.size.height

        if offsetY > contentHeight - height - 100 && !isLoading && currentPage < totalPages && !posts.isEmpty {
            loadPage(currentPage + 1, mode: .append, scrollToTop: false)
        }
    }
}

// MARK: - PostCellDelegate

extension ThreadDetailViewController: PostCellDelegate {
    func postCell(_ cell: PostCell, didTapLink url: URL) {
        if let link = ForumLinkParser.forumThreadLink(from: url) {
            promptOpenForumThread(link)
            return
        }
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "http" || scheme == "https" {
            let safari = SFSafariViewController(url: url)
            present(safari, animated: true)
        } else {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
    }

    /// 正文里点到本论坛帖子地址：先确认，再直接用客户端打开该帖。
    private func promptOpenForumThread(_ link: ForumThreadLink) {
        let pageText = link.pid == nil && (link.page ?? 1) > 1 ? "（第 \(link.page ?? 1) 页）" : ""
        let alert = UIAlertController(
            title: "检测到帖子地址",
            message: "是否进入帖子 #\(link.tid)\(pageText)？",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "进入帖子", style: .default) { [weak self] _ in
            self?.openForumThread(link)
        })
        present(alert, animated: true)
    }

    private func openForumThread(_ link: ForumThreadLink) {
        // 链接指向当前正在看的帖子：直接定位到对应页/楼层，不再重复推一个详情页
        if link.tid == thread.tid {
            if let pid = link.pid {
                pendingScrollPid = pid
                pendingHighlightPid = pid
                loadPage(1, mode: .replace, scrollToTop: false, useCache: false, targetPid: pid)
            } else if let page = link.page, page != currentPage, page <= max(totalPages, 1) {
                jumpToPage(page)
            } else {
                showToast("当前就是该帖子")
            }
            return
        }
        let targetThread = makeMinimalThread(tid: link.tid, title: "帖子 \(link.tid)")
        let detailVC = ThreadDetailViewController(
            thread: targetThread,
            initialPage: link.page ?? 1,
            targetPid: link.pid
        )
        navigationController?.pushViewController(detailVC, animated: true)
    }

    func postCellDidTapReply(_ cell: PostCell, post: ForumPost) {
        guard LoginManager.shared.isLoggedIn else {
            showLoginAlert()
            return
        }

        let replyVC = ReplyViewController(tid: thread.tid, reppost: post.pid)
        replyVC.delegate = self
        let navController = UINavigationController(rootViewController: replyVC)
        present(navController, animated: true)
    }

    func postCellDidUpdateLayout(_ cell: PostCell) {
        guard let indexPath = tableView.indexPath(for: cell), indexPath.row < displayItems.count else { return }
        heightCache.removeValue(forKey: displayItems[indexPath.row].post.pid)
        UIView.performWithoutAnimation {
            tableView.beginUpdates()
            tableView.endUpdates()
        }
    }

    func postCellDidTapEdit(_ cell: PostCell, post: ForumPost) {
        guard LoginManager.shared.isLoggedIn else {
            showLoginAlert()
            return
        }
        let editVC = EditPostViewController(
            tid: thread.tid,
            pid: post.pid,
            fid: thread.fid ?? 0,
            page: currentPage,
            floorNumber: post.floorNumber
        )
        editVC.delegate = self
        let navController = UINavigationController(rootViewController: editVC)
        present(navController, animated: true)
    }
}

// MARK: - EditPostViewControllerDelegate

extension ThreadDetailViewController: EditPostViewControllerDelegate {
    func editPostViewControllerDidSave(_ controller: EditPostViewController) {
        showAlert(title: "成功", message: "编辑已保存")
        refreshPosts()
    }

    func editPostViewControllerDidCancel(_ controller: EditPostViewController) {
        // Nothing to do
    }
}

// MARK: - ReplyViewControllerDelegate

extension ThreadDetailViewController: ReplyViewControllerDelegate {
    func replyViewControllerDidPost(_ controller: ReplyViewController) {
        // 回复页已关闭，直接刷新并定位到新回复（目标页优先取服务端跳转里的页码）
        showToast("回复已发送")
        pendingScrollPid = controller.postedPid
        let postedPage = controller.postedPage ?? 0
        let targetPage = postedPage > 0 ? postedPage : max(totalPages, 1)
        loadPage(targetPage, mode: .replace, scrollToTop: false, useCache: false)
    }

    func replyViewControllerDidCancel(_ controller: ReplyViewController) {
        // Nothing to do
    }
}

// MARK: - UIGestureRecognizerDelegate

extension ThreadDetailViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // 允许左右滑手势与列表本身的纵向滚动同时识别，横向滑动才触发
        return otherGestureRecognizer === tableView.panGestureRecognizer
    }
}

// MARK: - LoginViewControllerDelegate

extension ThreadDetailViewController: LoginViewControllerDelegate {
    func loginViewControllerDidLogin(_ controller: LoginViewController) {
        print("[ThreadDetail] Login completed, refreshing posts...")
        refreshPosts()
    }

    func loginViewControllerDidLoginWithForumData(_ controller: LoginViewController, forums: [Forum]) {
        print("[ThreadDetail] Login with forum data completed, refreshing posts...")
        refreshPosts()
    }

    func loginViewControllerDidCancel(_ controller: LoginViewController) {
        // Nothing to do
    }
}
