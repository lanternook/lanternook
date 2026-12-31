import UIKit

/// 侧栏「收藏」页：展示论坛「我的收藏」主题，打开时自动同步服务端并支持下拉刷新。
final class FavoritesViewController: UIViewController {

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private let refreshControl = UIRefreshControl()
    private var threads: [ForumThread] = []
    private var isSyncing = false

    override func viewDidLoad() {
        super.viewDidLoad()
        installDrawerMenuButton()
        setupUI()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadFavorites),
            name: FavoriteManager.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(previewImagesSettingChanged),
            name: PrefetchManager.previewImagesDidChangeNotification,
            object: nil
        )
        reloadFavorites()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadFavorites()
        syncFromServer()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupUI() {
        title = "收藏"
        view.backgroundColor = Theme.background

        tableView.backgroundColor = Theme.background
        tableView.separatorStyle = .none
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(ThreadCell.self, forCellReuseIdentifier: ThreadCell.identifier)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 78
        refreshControl.tintColor = Theme.primary
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        tableView.refreshControl = refreshControl
        view.addSubview(tableView)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        emptyLabel.text = "还没有收藏的帖子\n在帖子详情页点右上角 ☆ 即可收藏"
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
    }

    @objc private func reloadFavorites() {
        threads = FavoriteManager.shared.favoriteThreads
        if threads.isEmpty {
            if !LoginManager.shared.isLoggedIn {
                emptyLabel.text = "登录后自动同步论坛收藏"
            } else if isSyncing {
                emptyLabel.text = "正在同步论坛收藏…"
            } else {
                emptyLabel.text = "还没有收藏的帖子\n在帖子详情页点右上角 ☆ 即可收藏"
            }
            emptyLabel.isHidden = false
        } else {
            emptyLabel.isHidden = true
        }
        tableView.reloadData()
    }

    @objc private func handleRefresh() {
        syncFromServer(manual: true)
    }

    private func syncFromServer(manual: Bool = false) {
        guard !isSyncing else {
            if manual { refreshControl.endRefreshing() }
            return
        }
        guard LoginManager.shared.isLoggedIn else {
            refreshControl.endRefreshing()
            reloadFavorites()
            return
        }
        isSyncing = true
        if threads.isEmpty { reloadFavorites() }
        Task { [weak self] in
            do {
                _ = try await FavoriteManager.shared.refreshFromServer()
                await MainActor.run {
                    guard let self = self else { return }
                    self.isSyncing = false
                    self.refreshControl.endRefreshing()
                    self.reloadFavorites()
                }
            } catch {
                await MainActor.run {
                    guard let self = self else { return }
                    self.isSyncing = false
                    self.refreshControl.endRefreshing()
                    if self.threads.isEmpty {
                        self.emptyLabel.text = "同步收藏失败\n\(error.localizedDescription)\n下拉可重试"
                        self.emptyLabel.isHidden = false
                    }
                    self.tableView.reloadData()
                }
            }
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

    private func openThread(_ thread: ForumThread, page: Int) {
        ReadTracker.shared.markAsRead(tid: thread.tid)
        if let row = threads.firstIndex(where: { $0.tid == thread.tid }) {
            tableView.reloadRows(at: [IndexPath(row: row, section: 0)], with: .none)
        }
        let detailVC = ThreadDetailViewController(thread: thread, initialPage: page)
        navigationController?.pushViewController(detailVC, animated: true)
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
}

extension FavoritesViewController: UITableViewDataSource, UITableViewDelegate {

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

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let thread = threads[indexPath.row]
        openThread(thread, page: 1)
    }
}