import UIKit

/// 根容器：左侧抽屉承载「短消息 / 收藏 / 历史 / 我的」等入口、底部为常用版块入口（默认 Discovery + Buy & Sell），点版块即打开。
/// 点各页面左上角三横按钮（或从屏幕左边缘右滑）展开抽屉，点遮罩、再点菜单或选中条目收起。
final class RootDrawerViewController: UIViewController, UIGestureRecognizerDelegate {

    private enum DrawerPage: Hashable {
        case home
        case search
        case messages
        case postNotices
        case myThreads
        case myReplies
        case favorites
        case history
        case profile
    }

    private let drawerWidth: CGFloat = min(180, max(124, UIScreen.main.bounds.width * 0.36))

    private let drawerView = UIView()
    private let contentContainer = UIView()
    private let dimView = UIControl()

    private let settingsButton = UIButton(type: .system)
    private let searchButton = UIButton(type: .system)
    private let itemsStack = UIStackView()
    private let forumRowsStack = UIStackView()
    private let forumHeaderLabel = UILabel()
    private var menuRows: [(page: DrawerPage, row: DrawerRowControl)] = []

    private let menuItems: [(page: DrawerPage, title: String)] = [
        (.messages, "短消息"),
        (.postNotices, "帖子消息"),
        (.myThreads, "我的帖子"),
        (.myReplies, "我的回复"),
        (.favorites, "收藏"),
        (.history, "历史"),
        (.profile, "我的")
    ]

    private var navCache: [DrawerPage: UINavigationController] = [:]
    private var currentChildNav: UINavigationController?
    private var currentPage: DrawerPage = .home
    private(set) var isDrawerOpen = false

    private var edgePan: UIScreenEdgePanGestureRecognizer!

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        setupDrawer()
        setupContent()
        showPage(.home)

        let pan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdgePan(_:)))
        pan.edges = .left
        pan.delegate = self
        view.addGestureRecognizer(pan)
        edgePan = pan

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(forumSelectionChanged),
            name: ForumSelectionManager.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(forumSelectionChanged),
            name: ForumSelectionManager.activeForumDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(pasteboardDidChange),
            name: UIPasteboard.changedNotification,
            object: nil
        )
    }

    @objc private func pasteboardDidChange() {
        checkClipboardForForumThreadLink()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        contentContainer.layer.shadowPath = UIBezierPath(rect: contentContainer.bounds).cgPath
    }

    // MARK: - 剪贴板 / 论坛帖子链接

    private static let clipboardChangeCountKey = "last_handled_clipboard_change_count"

    /// 检查剪贴板里是否有新复制的 4D4Y / HiPDA 帖子地址；有则询问是否进入帖子。
    /// 仅在 App 回到前台，或用户刚在 App 内复制了链接时调用。
    func checkClipboardForForumThreadLink() {
        let pasteboard = UIPasteboard.general
        let changeCount = pasteboard.changeCount
        let lastHandled = UserDefaults.standard.object(forKey: Self.clipboardChangeCountKey) as? Int
        guard lastHandled != changeCount else { return }
        UserDefaults.standard.set(changeCount, forKey: Self.clipboardChangeCountKey)
        guard pasteboard.hasStrings,
              let text = pasteboard.string,
              let link = ForumLinkParser.forumThreadLink(in: text) else { return }

        // 等菜单/前台切换动画收尾后再弹确认框
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.promptOpenForumThreadFromClipboard(link)
        }
    }

    private func topPresenter() -> UIViewController {
        var vc: UIViewController = self
        while let presented = vc.presentedViewController, !presented.isBeingDismissed {
            vc = presented
        }
        return vc
    }

    private func promptOpenForumThreadFromClipboard(_ link: ForumThreadLink) {
        let presenter = topPresenter()
        // 已经弹着系统提示时不要叠弹
        if presenter is UIAlertController { return }
        let pageText = link.pid == nil && (link.page ?? 1) > 1 ? "（第 \(link.page ?? 1) 页）" : ""
        let alert = UIAlertController(
            title: "检测到帖子地址",
            message: "是否进入帖子 #\(link.tid)\(pageText)？",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "进入帖子", style: .default) { [weak self] _ in
            self?.openForumThreadFromAnywhere(link)
        })
        presenter.present(alert, animated: true)
    }

    private func openForumThreadFromAnywhere(_ link: ForumThreadLink) {
        let push: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.setDrawerOpen(false, animated: false)
            let nav: UINavigationController
            if let current = self.currentChildNav {
                nav = current
            } else {
                self.showPage(.home)
                nav = self.navController(for: .home)
            }
            let targetThread = makeMinimalThread(tid: link.tid, title: "帖子 \(link.tid)")
            let detailVC = ThreadDetailViewController(
                thread: targetThread,
                initialPage: link.page ?? 1,
                targetPid: link.pid
            )
            nav.pushViewController(detailVC, animated: true)
        }
        if presentedViewController != nil {
            dismiss(animated: false, completion: push)
        } else {
            push()
        }
    }

    // MARK: - 页面导航栈（各入口只创建一次，切换保留各自页面栈）

    private func navController(for page: DrawerPage) -> UINavigationController {
        if let cached = navCache[page] {
            return cached
        }
        let root: UIViewController
        switch page {
        case .home: root = HomeViewController()
        case .search: root = SearchViewController()
        case .messages: root = NotificationsViewController()
        case .postNotices: root = PostNoticesViewController()
        case .myThreads: root = MyContentViewController(mode: .threads)
        case .myReplies: root = MyContentViewController(mode: .replies)
        case .favorites: root = FavoritesViewController()
        case .history: root = HistoryViewController()
        case .profile: root = ProfileViewController()
        }
        let nav = UINavigationController(rootViewController: root)
        configureNavigationBar(nav)
        navCache[page] = nav
        return nav
    }

    private func configureNavigationBar(_ navController: UINavigationController) {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = Theme.card
        appearance.titleTextAttributes = [.foregroundColor: Theme.foreground]
        appearance.largeTitleTextAttributes = [.foregroundColor: Theme.foreground]
        appearance.shadowColor = .clear

        navController.navigationBar.standardAppearance = appearance
        navController.navigationBar.scrollEdgeAppearance = appearance
        navController.navigationBar.compactAppearance = appearance
        navController.navigationBar.tintColor = Theme.primary
    }

    // MARK: - 左侧栏

    private func setupDrawer() {
        drawerView.backgroundColor = Theme.background
        view.addSubview(drawerView)
        drawerView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            drawerView.topAnchor.constraint(equalTo: view.topAnchor),
            drawerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            drawerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            drawerView.widthAnchor.constraint(equalToConstant: drawerWidth)
        ])

        // 顶部工具图标：设置（齿轮）、搜索（放大镜）
        let gearConfig = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        settingsButton.setImage(UIImage(systemName: "gearshape", withConfiguration: gearConfig), for: .normal)
        settingsButton.tintColor = Theme.secondaryText
        settingsButton.accessibilityLabel = "设置"
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)

        searchButton.setImage(UIImage(systemName: "magnifyingglass", withConfiguration: gearConfig), for: .normal)
        searchButton.tintColor = Theme.secondaryText
        searchButton.accessibilityLabel = "搜索"
        searchButton.addTarget(self, action: #selector(searchTapped), for: .touchUpInside)

        let topBar = UIStackView(arrangedSubviews: [settingsButton, searchButton])
        topBar.axis = .horizontal
        topBar.alignment = .center
        topBar.spacing = 14
        drawerView.addSubview(topBar)
        topBar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: drawerView.safeAreaLayoutGuide.topAnchor, constant: 10),
            topBar.leadingAnchor.constraint(equalTo: drawerView.leadingAnchor, constant: 16),
            settingsButton.widthAnchor.constraint(equalToConstant: 34),
            settingsButton.heightAnchor.constraint(equalToConstant: 34),
            searchButton.widthAnchor.constraint(equalToConstant: 34),
            searchButton.heightAnchor.constraint(equalToConstant: 34)
        ])

        // 入口文字条目：短消息 / 收藏 / 历史 / 我的
        itemsStack.axis = .vertical
        itemsStack.spacing = 6
        drawerView.addSubview(itemsStack)
        itemsStack.translatesAutoresizingMaskIntoConstraints = false
        for item in menuItems {
            let row = DrawerRowControl(title: item.title, compact: false)
            row.addTarget(self, action: #selector(menuItemTapped(_:)), for: .touchUpInside)
            row.heightAnchor.constraint(equalToConstant: 42).isActive = true
            row.tag = menuRows.count
            itemsStack.addArrangedSubview(row)
            menuRows.append((item.page, row))
        }
        NSLayoutConstraint.activate([
            itemsStack.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 14),
            itemsStack.leadingAnchor.constraint(equalTo: drawerView.leadingAnchor, constant: 12),
            itemsStack.trailingAnchor.constraint(equalTo: drawerView.trailingAnchor, constant: -12)
        ])

        // 底部：版块选择（默认 Discovery + Buy & Sell）
        forumHeaderLabel.text = "版块"
        forumHeaderLabel.font = .systemFont(ofSize: 11, weight: .medium)
        forumHeaderLabel.textColor = Theme.secondaryText
        drawerView.addSubview(forumHeaderLabel)
        forumHeaderLabel.translatesAutoresizingMaskIntoConstraints = false

        forumRowsStack.axis = .vertical
        forumRowsStack.spacing = 8
        drawerView.addSubview(forumRowsStack)
        forumRowsStack.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            forumRowsStack.leadingAnchor.constraint(equalTo: drawerView.leadingAnchor, constant: 12),
            forumRowsStack.trailingAnchor.constraint(equalTo: drawerView.trailingAnchor, constant: -12),
            forumRowsStack.bottomAnchor.constraint(equalTo: drawerView.safeAreaLayoutGuide.bottomAnchor, constant: -12),

            forumHeaderLabel.leadingAnchor.constraint(equalTo: forumRowsStack.leadingAnchor, constant: 4),
            forumHeaderLabel.bottomAnchor.constraint(equalTo: forumRowsStack.topAnchor, constant: -6),

            itemsStack.bottomAnchor.constraint(lessThanOrEqualTo: forumHeaderLabel.topAnchor, constant: -12)
        ])

        rebuildForumRows()
        updateSelection()
    }

    private func rebuildForumRows() {
        forumRowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let forums = ForumSelectionManager.shared.selectedForums
        let activeFid = ForumSelectionManager.shared.activeFid
        for forum in forums {
            let row = DrawerRowControl(title: ForumSelectionManager.shared.shortName(for: forum), compact: true)
            row.setForumStyle(selected: forum.fid == activeFid)
            row.tag = forum.fid
            row.addTarget(self, action: #selector(forumRowTapped(_:)), for: .touchUpInside)
            row.heightAnchor.constraint(equalToConstant: 40).isActive = true
            forumRowsStack.addArrangedSubview(row)
        }
        let manageRow = DrawerRowControl(title: "选择版块…", compact: true)
        manageRow.setManageStyle()
        manageRow.addTarget(self, action: #selector(forumManageTapped), for: .touchUpInside)
        manageRow.heightAnchor.constraint(equalToConstant: 36).isActive = true
        forumRowsStack.addArrangedSubview(manageRow)
    }

    @objc private func forumSelectionChanged() {
        rebuildForumRows()
    }

    /// 当前打开版块高亮刷新（首页标题切换版块时同步侧栏）
    @objc private func activeForumChanged() {
        rebuildForumRows()
    }

    @objc private func forumRowTapped(_ sender: UIControl) {
        let fid = sender.tag
        guard fid > 0 else { return }
        // 点击版块 = 打开该版块列表，而不是取消选择
        ForumSelectionManager.shared.setActive(fid)
        if let nav = navCache[.home] {
            nav.popToRootViewController(animated: false)
        }
        showPage(.home)
        rebuildForumRows()
        setDrawerOpen(false, animated: true)
    }

    @objc private func forumManageTapped() {
        let picker = ForumPickerViewController()
        let nav = UINavigationController(rootViewController: picker)
        present(nav, animated: true)
    }

    @objc private func settingsTapped() {
        let settings = SettingsViewController()
        settings.navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "关闭",
            style: .plain,
            target: self,
            action: #selector(closeModal)
        )
        let nav = UINavigationController(rootViewController: settings)
        present(nav, animated: true)
    }

    @objc private func closeModal() {
        dismiss(animated: true)
    }

    @objc private func searchTapped() {
        showPage(.search)
        setDrawerOpen(false, animated: true)
    }

    // MARK: - 主内容区

    private func setupContent() {
        contentContainer.backgroundColor = Theme.background
        contentContainer.layer.shadowColor = UIColor.black.cgColor
        contentContainer.layer.shadowOpacity = 0
        contentContainer.layer.shadowRadius = 12
        contentContainer.layer.shadowOffset = CGSize(width: 2, height: 0)
        view.addSubview(contentContainer)
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            contentContainer.topAnchor.constraint(equalTo: view.topAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        dimView.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        dimView.alpha = 0
        dimView.isHidden = true
        dimView.isUserInteractionEnabled = false
        dimView.addTarget(self, action: #selector(dimTapped), for: .touchUpInside)
        contentContainer.addSubview(dimView)
        dimView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dimView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            dimView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            dimView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            dimView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor)
        ])
    }

    private func showPage(_ page: DrawerPage) {
        let nav = navController(for: page)
        if currentChildNav !== nav {
            if let old = currentChildNav {
                old.willMove(toParent: nil)
                old.view.removeFromSuperview()
                old.removeFromParent()
            }
            addChild(nav)
            nav.view.frame = contentContainer.bounds
            nav.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            // 插到最底层，保证遮罩 dimView 始终盖在页面之上
            contentContainer.insertSubview(nav.view, at: 0)
            nav.didMove(toParent: self)
            currentChildNav = nav
        }
        currentPage = page
        updateSelection()
    }

    private func updateSelection() {
        for item in menuRows {
            item.row.setActive(item.page == currentPage)
        }
    }

    // MARK: - 抽屉展开 / 收起

    func toggleDrawer(animated: Bool = true) {
        setDrawerOpen(!isDrawerOpen, animated: animated)
    }

    func setDrawerOpen(_ open: Bool, animated: Bool) {
        isDrawerOpen = open
        dimView.isUserInteractionEnabled = open
        if open {
            updateSelection()
            rebuildForumRows()
            view.bringSubviewToFront(contentContainer)
        }
        let offset = open ? drawerWidth : 0
        let apply = {
            self.contentContainer.transform = CGAffineTransform(translationX: offset, y: 0)
            self.dimView.alpha = open ? 1 : 0
            self.contentContainer.layer.shadowOpacity = open ? 0.28 : 0
        }
        if animated {
            if open { dimView.isHidden = false }
            UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut, .allowUserInteraction], animations: apply) { _ in
                self.dimView.isHidden = !open
            }
        } else {
            apply()
            dimView.isHidden = !open
        }
    }

    @objc private func dimTapped() {
        setDrawerOpen(false, animated: true)
    }

    @objc private func menuItemTapped(_ sender: UIControl) {
        let index = sender.tag
        guard index >= 0, index < menuRows.count else { return }
        let page = menuRows[index].page
        if page == currentPage, let nav = currentChildNav {
            // 再次点当前页：回到该页根视图
            nav.popToRootViewController(animated: false)
        }
        showPage(page)
        setDrawerOpen(false, animated: true)
    }

    // MARK: - 左边缘右滑展开

    @objc private func handleEdgePan(_ gesture: UIScreenEdgePanGestureRecognizer) {
        let translation = max(0, min(drawerWidth, gesture.translation(in: view).x))
        let progress = translation / drawerWidth
        switch gesture.state {
        case .began:
            updateSelection()
            rebuildForumRows()
            dimView.isHidden = false
            dimView.alpha = 0
            dimView.isUserInteractionEnabled = false
            contentContainer.layer.shadowOpacity = 0
        case .changed:
            contentContainer.transform = CGAffineTransform(translationX: translation, y: 0)
            dimView.alpha = progress
            contentContainer.layer.shadowOpacity = Float(0.28 * progress)
        case .ended, .cancelled:
            let velocity = gesture.velocity(in: view).x
            let shouldOpen = translation > drawerWidth * 0.4 || velocity > 450
            // 先把状态置为相反值，让 setDrawerOpen 走完整动画
            isDrawerOpen = !shouldOpen
            setDrawerOpen(shouldOpen, animated: true)
        default:
            break
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === edgePan {
            // 只有停在页面根视图时才允许边缘右滑开抽屉，避免和已推入页面的系统返回手势冲突
            return !isDrawerOpen && (currentChildNav?.viewControllers.count ?? 0) <= 1
        }
        return true
    }
}

// MARK: - 各主页面左上角的三横菜单按钮

extension UIViewController {
    func installDrawerMenuButton() {
        let item = UIBarButtonItem(
            image: Self.drawerMenuIcon(),
            style: .plain,
            target: self,
            action: #selector(drawerMenuButtonTapped)
        )
        item.tintColor = Theme.primary
        item.accessibilityLabel = "菜单"
        navigationItem.leftBarButtonItem = item
    }

    /// iOS 14 没有 line.3.horizontal 这个 SF Symbol，用旧名称兜底，再兜底手绘三横杠。
    private static func drawerMenuIcon() -> UIImage {
        if #available(iOS 15.0, *), let image = UIImage(systemName: "line.3.horizontal") {
            return image
        }
        if let legacy = UIImage(systemName: "line.horizontal.3") {
            return legacy
        }
        let size = CGSize(width: 24, height: 24)
        let renderer = UIGraphicsImageRenderer(size: size)
        let drawn = renderer.image { _ in
            UIColor.black.setStroke()
            let path = UIBezierPath()
            path.lineWidth = 2
            path.lineCapStyle = .round
            for y in [CGFloat(6), 12, 18] {
                path.move(to: CGPoint(x: 4, y: y))
                path.addLine(to: CGPoint(x: 20, y: y))
            }
            path.stroke()
        }
        return drawn.withRenderingMode(.alwaysTemplate)
    }

    @objc func drawerMenuButtonTapped() {
        (view.window?.rootViewController as? RootDrawerViewController)?.toggleDrawer()
    }
}

// MARK: - 侧栏条目（文字按钮样式，对照目标截图）

final class DrawerRowControl: UIControl {

    private let titleLabel = UILabel()
    private let compact: Bool

    init(title: String, compact: Bool = false) {
        self.compact = compact
        super.init(frame: .zero)
        layer.cornerRadius = 8
        backgroundColor = Theme.card

        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: compact ? 13 : 16, weight: .regular)
        titleLabel.textColor = Theme.foreground
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.6 : 1.0
        }
    }

    func setActive(_ active: Bool) {
        backgroundColor = active ? Theme.primary.withAlphaComponent(0.18) : Theme.card
        titleLabel.textColor = active ? Theme.primary : Theme.foreground
        titleLabel.font = .systemFont(ofSize: compact ? 13 : 16, weight: active ? .semibold : .regular)
    }

    func setForumStyle(selected: Bool) {
        backgroundColor = selected ? Theme.primary.withAlphaComponent(0.18) : Theme.card
        titleLabel.textColor = selected ? Theme.primary : Theme.foreground
        titleLabel.font = .systemFont(ofSize: 13, weight: selected ? .semibold : .regular)
    }

    func setManageStyle() {
        backgroundColor = .clear
        titleLabel.textColor = Theme.secondaryText
        titleLabel.font = .systemFont(ofSize: 12, weight: .regular)
    }
}