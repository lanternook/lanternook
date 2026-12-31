import UIKit
import SDWebImage

/// 紧凑的帖子列表行：无卡片、无圆角边框，左侧小头像 + 标题，第二行左侧作者、右侧 回复/浏览 + 时间，
/// 行底部一条细分隔线（对照原版列表的密度）。
class ThreadCell: UITableViewCell {

    static let identifier = "ThreadCell"

    private let avatarImageView = UIImageView()
    private let titleLabel = UILabel()
    private let authorLabel = UILabel()
    private let metaRightStack = UIStackView()
    private let pageBadgeButton = UIButton(type: .system)
    private let prefetchedIcon = UIImageView()
    private let replyIcon = UIImageView()
    private let statsLabel = UILabel()
    private let clockIcon = UIImageView()
    private let dateLabel = UILabel()
    private let separatorLine = UIView()
    private let thumbnailStrip = UIStackView()
    private var thumbnailViews: [UIImageView] = []
    private var authorBottomConstraint: NSLayoutConstraint?
    private var stripTopConstraint: NSLayoutConstraint?
    private var stripBottomConstraint: NSLayoutConstraint?
    private static let thumbnailSize: CGFloat = 56
    private var avatarTask: URLSessionDataTask?
    private var currentThread: ForumThread?
    /// 多页帖点「N页」按钮时回调（由列表控制器弹出跳页输入框）
    var onPageBadgeTapped: ((ForumThread) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        backgroundColor = Theme.background
        selectionStyle = .none

        // Avatar
        avatarImageView.backgroundColor = Theme.muted
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.layer.cornerRadius = 18
        avatarImageView.clipsToBounds = true
        avatarImageView.image = UIImage(systemName: "person.circle.fill")
        avatarImageView.tintColor = Theme.secondaryText

        // Title
        titleLabel.font = .systemFont(ofSize: 16, weight: .medium)
        titleLabel.textColor = Theme.titleText
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Author
        authorLabel.font = .systemFont(ofSize: 12)
        authorLabel.textColor = Theme.primary
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        authorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Right meta: (12页) ⚡（已预加载） 💬 0/114053  🕐 2022-06-13
        pageBadgeButton.titleLabel?.font = .systemFont(ofSize: 11, weight: .medium)
        pageBadgeButton.setTitleColor(Theme.primary, for: .normal)
        pageBadgeButton.backgroundColor = Theme.secondary
        pageBadgeButton.layer.cornerRadius = 9
        pageBadgeButton.contentEdgeInsets = UIEdgeInsets(top: 1, left: 6, bottom: 1, right: 6)
        pageBadgeButton.isHidden = true
        pageBadgeButton.accessibilityLabel = "跳转到指定页"
        pageBadgeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        pageBadgeButton.setContentHuggingPriority(.required, for: .horizontal)
        pageBadgeButton.addTarget(self, action: #selector(pageBadgeTapped), for: .touchUpInside)

        let smallConfig = UIImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        prefetchedIcon.image = UIImage(systemName: "bolt.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
        prefetchedIcon.tintColor = .systemOrange
        prefetchedIcon.contentMode = .scaleAspectFit
        prefetchedIcon.isHidden = true

        replyIcon.image = UIImage(systemName: "bubble.left", withConfiguration: smallConfig)
        replyIcon.tintColor = Theme.secondaryText
        replyIcon.contentMode = .scaleAspectFit

        statsLabel.font = .systemFont(ofSize: 12)
        statsLabel.textColor = Theme.secondaryText
        statsLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        statsLabel.setContentHuggingPriority(.required, for: .horizontal)

        clockIcon.image = UIImage(systemName: "clock", withConfiguration: smallConfig)
        clockIcon.tintColor = Theme.secondaryText
        clockIcon.contentMode = .scaleAspectFit

        dateLabel.font = .systemFont(ofSize: 12)
        dateLabel.textColor = Theme.secondaryText
        dateLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        dateLabel.setContentHuggingPriority(.required, for: .horizontal)

        metaRightStack.axis = .horizontal
        metaRightStack.alignment = .center
        metaRightStack.spacing = 3
        metaRightStack.addArrangedSubview(pageBadgeButton)
        metaRightStack.addArrangedSubview(prefetchedIcon)
        metaRightStack.addArrangedSubview(replyIcon)
        metaRightStack.addArrangedSubview(statsLabel)
        metaRightStack.addArrangedSubview(clockIcon)
        metaRightStack.addArrangedSubview(dateLabel)
        metaRightStack.setCustomSpacing(5, after: pageBadgeButton)
        metaRightStack.setCustomSpacing(4, after: prefetchedIcon)
        metaRightStack.setCustomSpacing(8, after: statsLabel)
        metaRightStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        separatorLine.backgroundColor = Theme.separatorLine

        // 预取到的缩略图：横向排列在标题下方（取到前整条隐藏）
        thumbnailStrip.axis = .horizontal
        thumbnailStrip.alignment = .center
        thumbnailStrip.spacing = 6
        thumbnailStrip.isHidden = true
        for _ in 0..<PrefetchManager.maxThumbnailsPerThread {
            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.layer.cornerRadius = 6
            imageView.backgroundColor = Theme.muted
            imageView.isHidden = true
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.widthAnchor.constraint(equalToConstant: Self.thumbnailSize).isActive = true
            imageView.heightAnchor.constraint(equalToConstant: Self.thumbnailSize).isActive = true
            thumbnailStrip.addArrangedSubview(imageView)
            thumbnailViews.append(imageView)
        }

        contentView.addSubview(avatarImageView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(authorLabel)
        contentView.addSubview(metaRightStack)
        contentView.addSubview(thumbnailStrip)
        contentView.addSubview(separatorLine)

        setupConstraints()
    }

    private func setupConstraints() {
        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        authorLabel.translatesAutoresizingMaskIntoConstraints = false
        metaRightStack.translatesAutoresizingMaskIntoConstraints = false
        thumbnailStrip.translatesAutoresizingMaskIntoConstraints = false
        separatorLine.translatesAutoresizingMaskIntoConstraints = false

        let authorBottom = authorLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12)
        authorBottomConstraint = authorBottom
        let stripTop = thumbnailStrip.topAnchor.constraint(equalTo: authorLabel.bottomAnchor, constant: 8)
        stripTopConstraint = stripTop
        let stripBottom = thumbnailStrip.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10)
        stripBottomConstraint = stripBottom

        NSLayoutConstraint.activate([
            authorBottom,
            avatarImageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            avatarImageView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            avatarImageView.widthAnchor.constraint(equalToConstant: 36),
            avatarImageView.heightAnchor.constraint(equalToConstant: 36),

            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: avatarImageView.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),

            authorLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 5),
            authorLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),

            thumbnailStrip.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            thumbnailStrip.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -10),

            metaRightStack.centerYAnchor.constraint(equalTo: authorLabel.centerYAnchor),
            metaRightStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            metaRightStack.leadingAnchor.constraint(greaterThanOrEqualTo: authorLabel.trailingAnchor, constant: 8),

            pageBadgeButton.heightAnchor.constraint(equalToConstant: 18),
            prefetchedIcon.widthAnchor.constraint(equalToConstant: 11),
            prefetchedIcon.heightAnchor.constraint(equalToConstant: 11),
            replyIcon.widthAnchor.constraint(equalToConstant: 12),
            replyIcon.heightAnchor.constraint(equalToConstant: 12),
            clockIcon.widthAnchor.constraint(equalToConstant: 12),
            clockIcon.heightAnchor.constraint(equalToConstant: 12),

            separatorLine.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 0),
            separatorLine.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: 0),
            separatorLine.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: 0),
            separatorLine.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale)
        ])
    }

    func configure(with thread: ForumThread) {
        currentThread = thread
        titleLabel.text = thread.title
        if let forumName = thread.forumName, !forumName.isEmpty {
            let attr = NSMutableAttributedString(
                string: thread.author,
                attributes: [
                    .foregroundColor: Theme.primary,
                    .font: UIFont.systemFont(ofSize: 12)
                ]
            )
            attr.append(NSAttributedString(
                string: " · \(forumName)",
                attributes: [
                    .foregroundColor: Theme.secondaryText,
                    .font: UIFont.systemFont(ofSize: 12)
                ]
            ))
            authorLabel.attributedText = attr
        } else {
            authorLabel.textColor = Theme.primary
            authorLabel.text = thread.author
        }
        statsLabel.text = "\(thread.replyCount)/\(thread.viewCount)"
        dateLabel.text = thread.lastPostDate

        // Load avatar from URL based on authorUid
        let avatarUrlString = "https://img02.4d4y.com/forum/uc_server/data/avatar/" + formatUidForAvatar(thread.authorUid) + "_avatar_middle.jpg"
        if let avatarUrl = URL(string: avatarUrlString) {
            loadAvatar(from: avatarUrl)
        }

        // 超过 1 页的帖子显示「N页」徽标，点击可直接跳到指定页
        let pageCount = thread.pageCount
        pageBadgeButton.setTitle("\(pageCount)页", for: .normal)
        pageBadgeButton.isHidden = pageCount <= 1

        // 已预加载（首楼已缓存）显示闪电标记
        prefetchedIcon.isHidden = !PrefetchManager.shared.isPrefetched(tid: thread.tid)
        // 预取到的缩略图显示在标题下方，预览帖子内容；设置里关闭「显示预览图」则保持纯文字简洁模式
        let thumbnails = PrefetchManager.shared.showPreviewImages
            ? PrefetchManager.shared.thumbnailURLs(tid: thread.tid)
            : []
        configureThumbnails(thumbnails)

        // Gray out title if thread has been read
        if ReadTracker.shared.isRead(tid: thread.tid) {
            titleLabel.textColor = Theme.secondaryText
        } else {
            titleLabel.textColor = Theme.titleText
        }
    }

    @objc private func pageBadgeTapped() {
        guard let thread = currentThread else { return }
        onPageBadgeTapped?(thread)
    }

    private func configureThumbnails(_ urls: [URL]) {
        let hasThumbnails = !urls.isEmpty
        if hasThumbnails {
            authorBottomConstraint?.isActive = false
            stripTopConstraint?.isActive = true
            stripBottomConstraint?.isActive = true
        } else {
            stripTopConstraint?.isActive = false
            stripBottomConstraint?.isActive = false
            authorBottomConstraint?.isActive = true
        }
        thumbnailStrip.isHidden = !hasThumbnails
        for (index, imageView) in thumbnailViews.enumerated() {
            if index < urls.count {
                imageView.isHidden = false
                imageView.backgroundColor = Theme.muted
                imageView.sd_setImage(with: urls[index], placeholderImage: nil)
            } else {
                imageView.isHidden = true
                imageView.sd_cancelCurrentImageLoad()
                imageView.image = nil
            }
        }
    }

    private func formatUidForAvatar(_ uid: Int) -> String {
        // Format: 000/XX/XX/XX for UID like 512300 -> "000/51/23/00"
        let uidString = String(format: "%06d", uid)
        let part1 = String(uidString.prefix(2))
        let part2 = String(uidString.dropFirst(2).prefix(2))
        let part3 = String(uidString.suffix(2))
        return "000/\(part1)/\(part2)/\(part3)"
    }

    private func loadAvatar(from url: URL) {
        avatarTask?.cancel()
        avatarTask = URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            if let data = data, error == nil, let image = UIImage(data: data) {
                DispatchQueue.main.async {
                    self?.avatarImageView.image = image
                }
            }
        }
        avatarTask?.resume()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        avatarTask?.cancel()
        avatarTask = nil
        avatarImageView.image = UIImage(systemName: "person.circle.fill")
        titleLabel.text = nil
        authorLabel.text = nil
        statsLabel.text = nil
        dateLabel.text = nil
        prefetchedIcon.isHidden = true
        currentThread = nil
        pageBadgeButton.isHidden = true
        for imageView in thumbnailViews {
            imageView.sd_cancelCurrentImageLoad()
            imageView.image = nil
            imageView.isHidden = true
        }
        stripTopConstraint?.isActive = false
        stripBottomConstraint?.isActive = false
        thumbnailStrip.isHidden = true
        authorBottomConstraint?.isActive = true
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        UIView.animate(withDuration: 0.12) {
            self.contentView.alpha = highlighted ? 0.55 : 1.0
        }
    }
}