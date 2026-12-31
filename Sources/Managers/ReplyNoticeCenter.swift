import UIKit

/// 轮询 notice.php?filter=threads，出现新的未读回复时在顶部弹出提示条。
final class ReplyNoticeCenter {
    static let shared = ReplyNoticeCenter()

    private var timer: Timer?
    private var isPolling = false
    private let defaults = UserDefaults.standard
    private var banner: NoticeBannerControl?
    private var dismissWork: DispatchWorkItem?

    private init() {}

    func start() {
        guard timer == nil else { return }
        poll()
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            self?.poll()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func seenKey(uid: Int) -> String {
        return "notice_seen_keys_\(uid)"
    }

    func poll() {
        guard LoginManager.shared.isLoggedIn, !isPolling else { return }
        let uid = LoginManager.shared.uid
        guard uid > 0 else { return }
        isPolling = true
        Task { [weak self] in
            defer {
                DispatchQueue.main.async { self?.isPolling = false }
            }
            do {
                let html = try await NetworkManager.shared.fetchNoticeHTML()
                if html.contains("logging.php?action=login") { return }
                let items = ExtraListParser.parseNotices(html)
                await MainActor.run {
                    self?.handle(items: items, uid: uid)
                }
            } catch {
                // 轮询失败静默忽略，下个周期重试
            }
        }
    }

    private func handle(items: [PostNoticeItem], uid: Int) {
        let key = seenKey(uid: uid)
        let unread = items.filter {
            $0.isNew && ($0.kind == .threadReply || $0.kind == .reply || $0.kind == .quote)
        }
        let currentKeys = unread.map { $0.key }
        guard let stored = defaults.array(forKey: key) as? [String] else {
            // 首次运行：把当前未读记为基线，避免装好后立刻弹旧消息
            defaults.set(currentKeys, forKey: key)
            return
        }
        let storedSet = Set(stored)
        let unseen = unread.first { !storedSet.contains($0.key) }
        let merged = Array((currentKeys + stored).prefix(300))
        defaults.set(merged, forKey: key)
        if let item = unseen {
            showBanner(for: item)
        }
    }

    private func showBanner(for item: PostNoticeItem) {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }) else { return }

        dismissBanner(animated: false)

        let banner = NoticeBannerControl(item: item)
        banner.onTap = { [weak self] in
            self?.dismissBanner(animated: true)
            self?.openThread(for: item)
        }
        banner.translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(banner)
        let topAnchor = window.safeAreaLayoutGuide.topAnchor
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            banner.leadingAnchor.constraint(equalTo: window.leadingAnchor, constant: 12),
            banner.trailingAnchor.constraint(equalTo: window.trailingAnchor, constant: -12)
        ])
        self.banner = banner
        banner.alpha = 0
        banner.transform = CGAffineTransform(translationX: 0, y: -90)
        UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut]) {
            banner.alpha = 1
            banner.transform = .identity
        }
        let work = DispatchWorkItem { [weak self] in
            self?.dismissBanner(animated: true)
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    private func dismissBanner(animated: Bool) {
        dismissWork?.cancel()
        dismissWork = nil
        guard let banner = banner else { return }
        self.banner = nil
        if animated {
            UIView.animate(withDuration: 0.22, animations: {
                banner.alpha = 0
                banner.transform = CGAffineTransform(translationX: 0, y: -90)
            }, completion: { _ in
                banner.removeFromSuperview()
            })
        } else {
            banner.removeFromSuperview()
        }
    }

    private func openThread(for item: PostNoticeItem) {
        guard let tid = item.tid, tid > 0 else { return }
        let thread = makeMinimalThread(tid: tid, title: item.title, author: item.author, time: item.time)
        let detailVC = ThreadDetailViewController(thread: thread, initialPage: 1, targetPid: item.pid)
        guard let top = UIApplication.shared.topMostViewController() else { return }
        if let nav = top.navigationController {
            nav.pushViewController(detailVC, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: detailVC)
            top.present(nav, animated: true)
        }
    }
}

private final class NoticeBannerControl: UIControl {
    var onTap: (() -> Void)?
    private let item: PostNoticeItem

    init(item: PostNoticeItem) {
        self.item = item
        super.init(frame: .zero)
        backgroundColor = Theme.card
        layer.cornerRadius = 12
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 4)
        Theme.applyBorder(self)

        let dot = UIView()
        dot.backgroundColor = Theme.primary
        dot.layer.cornerRadius = 4
        dot.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = UILabel()
        titleLabel.text = "帖子有新回复"
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = Theme.primary

        let bodyLabel = UILabel()
        let author = item.author.isEmpty ? "有人" : item.author
        bodyLabel.text = "\(author) 回复了《\(item.title)》"
        bodyLabel.font = .systemFont(ofSize: 14)
        bodyLabel.textColor = Theme.foreground
        bodyLabel.numberOfLines = 2

        let textStack = UIStackView(arrangedSubviews: [titleLabel, bodyLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(dot)
        addSubview(textStack)
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
            textStack.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 10),
            textStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            textStack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
        ])
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func tapped() {
        onTap?()
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1.0 }
    }
}
