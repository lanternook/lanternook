import UIKit

// MARK: - 通用列表单元格

final class ExtraListCell: UITableViewCell {
    static let reuseId = "ExtraListCell"

    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let metaLabel = UILabel()
    private let stack = UIStackView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = Theme.card
        contentView.backgroundColor = Theme.card
        selectionStyle = .default

        titleLabel.font = .systemFont(ofSize: 16, weight: .medium)
        titleLabel.textColor = Theme.foreground
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        detailLabel.font = .systemFont(ofSize: 13)
        detailLabel.textColor = Theme.secondaryText
        detailLabel.numberOfLines = 2
        detailLabel.lineBreakMode = .byTruncatingTail

        metaLabel.font = .systemFont(ofSize: 12)
        metaLabel.textColor = Theme.secondaryText
        metaLabel.numberOfLines = 1

        stack.axis = .vertical
        stack.spacing = 4
        stack.alignment = .fill
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(detailLabel)
        stack.addArrangedSubview(metaLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, detail: String?, meta: String, highlight: Bool = false) {
        backgroundColor = Theme.card
        contentView.backgroundColor = Theme.card
        titleLabel.text = title
        titleLabel.textColor = highlight ? Theme.primary : Theme.foreground
        titleLabel.font = .systemFont(ofSize: 16, weight: highlight ? .semibold : .medium)
        detailLabel.text = detail
        detailLabel.isHidden = (detail ?? "").isEmpty
        metaLabel.text = meta
        metaLabel.isHidden = meta.isEmpty
    }
}

// MARK: - 帖子消息

final class PostNoticesViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let refreshControl = UIRefreshControl()
    private let emptyLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private var items: [PostNoticeItem] = []
    private var isLoading = false
    private var loadGeneration = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "帖子消息"
        view.backgroundColor = Theme.background
        installDrawerMenuButton()

        emptyLabel.font = .systemFont(ofSize: 15)
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.text = "暂无帖子消息"
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        tableView.backgroundColor = Theme.background
        tableView.separatorColor = Theme.separatorLine
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 88
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(ExtraListCell.self, forCellReuseIdentifier: ExtraListCell.reuseId)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        tableView.refreshControl = refreshControl

        spinner.color = Theme.secondaryText
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)

        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        load()
    }

    @objc private func handleRefresh() {
        load()
    }

    private func load() {
        guard LoginManager.shared.isLoggedIn else {
            items = []
            emptyLabel.text = "请先登录后再查看帖子消息"
            emptyLabel.isHidden = false
            refreshControl.endRefreshing()
            tableView.reloadData()
            return
        }
        guard !isLoading else { return }
        isLoading = true
        loadGeneration += 1
        let generation = loadGeneration
        if items.isEmpty { spinner.startAnimating() }
        emptyLabel.isHidden = true
        Task { [weak self] in
            defer {
                DispatchQueue.main.async {
                    self?.isLoading = false
                    self?.spinner.stopAnimating()
                    self?.refreshControl.endRefreshing()
                }
            }
            do {
                let html = try await NetworkManager.shared.fetchNoticeHTML()
                guard self?.loadGeneration == generation else { return }
                if html.contains("logging.php?action=login") {
                    await MainActor.run {
                        self?.items = []
                        self?.emptyLabel.text = "请先登录后再查看帖子消息"
                        self?.emptyLabel.isHidden = false
                        self?.tableView.reloadData()
                    }
                    return
                }
                let parsed = ExtraListParser.parseNotices(html).filter { $0.kind != .system }
                await MainActor.run {
                    self?.items = parsed
                    self?.emptyLabel.text = "暂无帖子消息"
                    self?.emptyLabel.isHidden = !parsed.isEmpty
                    self?.tableView.reloadData()
                }
            } catch {
                await MainActor.run {
                    if self?.items.isEmpty ?? true {
                        self?.emptyLabel.text = "加载失败：\(error.localizedDescription)"
                        self?.emptyLabel.isHidden = false
                    }
                }
            }
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return items.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: ExtraListCell.reuseId, for: indexPath) as! ExtraListCell
        let item = items[indexPath.row]
        cell.configure(
            title: item.title,
            detail: item.info,
            meta: item.time,
            highlight: item.isNew
        )
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let item = items[indexPath.row]
        guard let tid = item.tid, tid > 0 else { return }
        let thread = makeMinimalThread(tid: tid, title: item.title, author: item.author, time: item.time)
        let detailVC = ThreadDetailViewController(thread: thread, initialPage: 1, targetPid: item.pid)
        navigationController?.pushViewController(detailVC, animated: true)
    }
}

// MARK: - 我的帖子 / 我的回复

final class MyContentViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    enum Mode {
        case threads
        case replies

        var title: String { self == .threads ? "我的帖子" : "我的回复" }
        var itemParam: String { self == .threads ? "threads" : "posts" }
        var emptyText: String { self == .threads ? "暂无我的帖子" : "暂无我的回复" }
    }

    private let mode: Mode
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let refreshControl = UIRefreshControl()
    private let emptyLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let footerSpinner = UIActivityIndicatorView(style: .medium)
    private var items: [MyContentItem] = []
    private var page = 1
    private var hasMore = true
    private var isLoading = false
    private var loadGeneration = 0

    init(mode: Mode) {
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = mode.title
        view.backgroundColor = Theme.background
        installDrawerMenuButton()

        emptyLabel.font = .systemFont(ofSize: 15)
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.text = mode.emptyText
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        tableView.backgroundColor = Theme.background
        tableView.separatorColor = Theme.separatorLine
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 92
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(ExtraListCell.self, forCellReuseIdentifier: ExtraListCell.reuseId)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        tableView.refreshControl = refreshControl

        spinner.color = Theme.secondaryText
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)

        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        load(reset: true)
    }

    @objc private func handleRefresh() {
        load(reset: true)
    }

    private func load(reset: Bool) {
        guard LoginManager.shared.isLoggedIn else {
            items = []
            page = 1
            hasMore = false
            emptyLabel.text = "请先登录后再查看\(mode.title)"
            emptyLabel.isHidden = false
            refreshControl.endRefreshing()
            tableView.reloadData()
            return
        }
        if isLoading { return }
        if reset {
            page = 1
            hasMore = true
            loadGeneration += 1
        }
        guard hasMore else {
            refreshControl.endRefreshing()
            return
        }
        let generation = loadGeneration
        let targetPage = page
        let currentMode = mode
        isLoading = true
        if items.isEmpty { spinner.startAnimating() }
        footerSpinner.startAnimating()
        emptyLabel.isHidden = true
        Task { [weak self] in
            defer {
                DispatchQueue.main.async {
                    self?.isLoading = false
                    self?.spinner.stopAnimating()
                    self?.footerSpinner.stopAnimating()
                    self?.refreshControl.endRefreshing()
                }
            }
            do {
                let html = try await NetworkManager.shared.fetchMyContentHTML(item: currentMode.itemParam, page: targetPage)
                guard self?.loadGeneration == generation else { return }
                if html.contains("logging.php?action=login") {
                    await MainActor.run {
                        self?.items = []
                        self?.hasMore = false
                        self?.emptyLabel.text = "请先登录后再查看\(currentMode.title)"
                        self?.emptyLabel.isHidden = false
                        self?.tableView.reloadData()
                    }
                    return
                }
                let result: MyContentPage = currentMode == .threads
                    ? ExtraListParser.parseMyThreads(html, page: targetPage)
                    : ExtraListParser.parseMyReplies(html, page: targetPage)
                await MainActor.run {
                    guard let self = self else { return }
                    if reset {
                        self.items = result.items
                    } else {
                        self.items.append(contentsOf: result.items)
                    }
                    self.hasMore = result.hasMore && !result.items.isEmpty
                    self.page = targetPage + 1
                    self.emptyLabel.text = self.mode.emptyText
                    self.emptyLabel.isHidden = !self.items.isEmpty
                    self.tableView.reloadData()
                }
            } catch {
                await MainActor.run {
                    if self?.items.isEmpty ?? true {
                        self?.emptyLabel.text = "加载失败：\(error.localizedDescription)"
                        self?.emptyLabel.isHidden = false
                    }
                }
            }
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return items.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: ExtraListCell.reuseId, for: indexPath) as! ExtraListCell
        let item = items[indexPath.row]
        let detail: String? = mode == .replies ? item.replyText : nil
        let metaParts = [item.forumName, item.time].compactMap { $0 }.filter { !$0.isEmpty }
        cell.configure(title: item.title, detail: detail, meta: metaParts.joined(separator: " · "))
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let item = items[indexPath.row]
        guard let tid = item.tid, tid > 0 else { return }
        let detailVC = ThreadDetailViewController(
            thread: makeMinimalThread(tid: tid, title: item.title, time: item.time),
            initialPage: 1,
            targetPid: item.pid
        )
        navigationController?.pushViewController(detailVC, animated: true)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offsetY = scrollView.contentOffset.y
        let contentHeight = scrollView.contentSize.height
        let height = scrollView.frame.height
        if contentHeight > 0 && offsetY > contentHeight - height - 240 && hasMore && !isLoading {
            load(reset: false)
        }
    }
}
