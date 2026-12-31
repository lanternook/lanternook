import UIKit

/// 侧栏「历史」页：最近浏览过的帖子（RecentThreadsManager 本地保存）。
final class HistoryViewController: UIViewController {

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private var items: [RecentThread] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        installDrawerMenuButton()
        setupUI()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadHistory),
            name: RecentThreadsManager.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(previewImagesSettingChanged),
            name: PrefetchManager.previewImagesDidChangeNotification,
            object: nil
        )
        reloadHistory()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadHistory()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupUI() {
        title = "历史"
        view.backgroundColor = Theme.background

        let clearItem = UIBarButtonItem(title: "清空", style: .plain, target: self, action: #selector(clearTapped))
        clearItem.tintColor = Theme.primary
        navigationItem.rightBarButtonItem = clearItem

        tableView.backgroundColor = Theme.background
        tableView.separatorStyle = .none
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(ThreadCell.self, forCellReuseIdentifier: ThreadCell.identifier)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 78
        view.addSubview(tableView)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        emptyLabel.text = "暂无浏览历史"
        emptyLabel.textAlignment = .center
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.font = .systemFont(ofSize: 15)
        emptyLabel.isHidden = true
        view.addSubview(emptyLabel)

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    @objc private func reloadHistory() {
        items = RecentThreadsManager.shared.items
        emptyLabel.isHidden = !items.isEmpty
        tableView.reloadData()
    }

    @objc private func previewImagesSettingChanged() {
        guard isViewLoaded else { return }
        let paths = tableView.indexPathsForVisibleRows ?? []
        guard !paths.isEmpty else { return }
        UIView.performWithoutAnimation {
            tableView.reloadRows(at: paths, with: .none)
        }
    }

    @objc private func clearTapped() {
        guard !items.isEmpty else { return }
        let alert = UIAlertController(title: "清空浏览历史？", message: "清空后不可恢复", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "清空", style: .destructive) { _ in
            RecentThreadsManager.shared.clear()
        })
        present(alert, animated: true)
    }
}

extension HistoryViewController: UITableViewDataSource, UITableViewDelegate {

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return items.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: ThreadCell.identifier, for: indexPath) as? ThreadCell else {
            return UITableViewCell()
        }
        var thread = items[indexPath.row].thread
        if thread.forumName == nil {
            thread.forumName = items[indexPath.row].forumName
        }
        cell.configure(with: thread)
        cell.onPageBadgeTapped = nil
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let item = items[indexPath.row]
        var thread = item.thread
        if thread.forumName == nil {
            thread.forumName = item.forumName
        }
        let detailVC = ThreadDetailViewController(thread: thread)
        navigationController?.pushViewController(detailVC, animated: true)
    }
}