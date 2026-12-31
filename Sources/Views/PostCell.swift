import UIKit
import SafariServices
import SDWebImage

protocol PostCellDelegate: AnyObject {
    func postCellDidTapReply(_ cell: PostCell, post: ForumPost)
    func postCellDidTapEdit(_ cell: PostCell, post: ForumPost)
    func postCellDidUpdateLayout(_ cell: PostCell)
}

/// 引用块：独立卡片 + 贯穿整个块高度的左侧竖线，和正文清晰隔离。
private final class QuoteCardView: UIView {
    private let accentBar = UIView()
    private let headerLabel = UILabel()
    private let contentLabel = UILabel()
    private let textStack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.card
        layer.cornerRadius = 8
        layer.masksToBounds = true
        Theme.applyBorder(self, width: 0.5)

        accentBar.backgroundColor = Theme.primary.withAlphaComponent(0.6)
        accentBar.layer.cornerRadius = 1.5
        accentBar.translatesAutoresizingMaskIntoConstraints = false

        headerLabel.font = .systemFont(ofSize: 12, weight: .medium)
        headerLabel.textColor = Theme.secondaryText
        headerLabel.numberOfLines = 1
        headerLabel.lineBreakMode = .byTruncatingTail

        contentLabel.font = .systemFont(ofSize: max(11, ReadingSettings.shared.fontSize - 1))
        contentLabel.textColor = Theme.bodyText
        contentLabel.numberOfLines = 0
        contentLabel.lineBreakMode = .byWordWrapping
        contentLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        textStack.axis = .vertical
        textStack.spacing = 4
        textStack.alignment = .fill
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.addArrangedSubview(headerLabel)
        textStack.addArrangedSubview(contentLabel)

        addSubview(accentBar)
        addSubview(textStack)

        NSLayoutConstraint.activate([
            accentBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            accentBar.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            accentBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            accentBar.widthAnchor.constraint(equalToConstant: 3),

            textStack.leadingAnchor.constraint(equalTo: accentBar.trailingAnchor, constant: 8),
            textStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            textStack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(authorAndTime: String, contentText: String) {
        let header = authorAndTime
            .replacingOccurrences(of: " 发表于 ", with: " · ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        headerLabel.text = header
        headerLabel.isHidden = header.isEmpty
        contentLabel.text = contentText
        contentLabel.isHidden = contentText.isEmpty
        contentLabel.font = .systemFont(ofSize: max(11, ReadingSettings.shared.fontSize - 1))
        textStack.setCustomSpacing(header.isEmpty ? 0 : 4, after: headerLabel)
    }
}

class PostCell: UITableViewCell {

    static let identifier = "PostCell"

    weak var delegate: PostCellDelegate?

    private let containerView = UIView()
    private let avatarView = UIImageView()
    private let authorNameLabel = UILabel()
    private let pinnedBadge = UIView()
    private let pinnedLabel = UILabel()
    private let pinIcon = UIImageView()
    private let dateLabel = UILabel()
    private let floorLabel = UILabel()  // Shows floor number like "1楼"
    private let titleLabel = UILabel()
    private let contentStackView = UIStackView()
    private let statsContainer = UIView()
    private let replyCountView = UIStackView()
    private let replyIcon = UIImageView()
    private let replyLabel = UILabel()
    private let viewCountView = UIStackView()
    private let viewIcon = UIImageView()
    private let viewLabel = UILabel()
    private let replyButton = UIButton(type: .system)  // Reply button for each post
    private let editButton = UIButton(type: .system)   // Edit button (own posts only)
    private let separatorLine = UIView()
    // 回复楼层的视觉标识：左侧竖条 + 顶部「↳ 回复 N楼 @作者」提示行 + 整行缩进 + 独立卡片
    private let replyAccentBar = UIView()
    private let replyHeaderLabel = UILabel()
    private var containerLeadingConstraint: NSLayoutConstraint!
    private var containerTrailingConstraint: NSLayoutConstraint!
    private var containerTopConstraint: NSLayoutConstraint!
    private var containerBottomConstraint: NSLayoutConstraint!
    private var avatarTopNormalConstraint: NSLayoutConstraint!
    private var avatarTopReplyConstraint: NSLayoutConstraint!

    private var imageViews: [UIImageView] = []
    private var currentPost: ForumPost?
    private var currentImageURLs: [String] = []
    /// 与 currentImageURLs 一一对应的原图地址（列表只加载缩略图，点开才加载原图）
    private var currentFullImageURLs: [String] = []
    private var imageHeightConstraints: [NSLayoutConstraint] = []
    private var currentAvailableImageWidth: CGFloat = 300

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        selectionStyle = .none
        backgroundColor = Theme.background

        // Container：全宽扁平行，不再使用圆角卡片；作为回复楼层时改为缩进的独立卡片
        containerView.backgroundColor = .clear
        separatorLine.backgroundColor = Theme.separatorLine

        replyAccentBar.backgroundColor = Theme.primary.withAlphaComponent(0.7)
        replyAccentBar.layer.cornerRadius = 1.5
        replyAccentBar.isHidden = true

        replyHeaderLabel.font = .systemFont(ofSize: 12, weight: .medium)
        replyHeaderLabel.textColor = Theme.primary
        replyHeaderLabel.numberOfLines = 1
        replyHeaderLabel.lineBreakMode = .byTruncatingTail
        replyHeaderLabel.isHidden = true

        // Avatar
        avatarView.backgroundColor = Theme.muted
        avatarView.contentMode = .scaleAspectFill
        avatarView.layer.cornerRadius = 17
        avatarView.layer.masksToBounds = true
        avatarView.image = UIImage(systemName: "person.circle.fill")
        avatarView.tintColor = Theme.secondaryText

        // Author name
        authorNameLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        authorNameLabel.textColor = Theme.titleText
        authorNameLabel.numberOfLines = 1
        authorNameLabel.lineBreakMode = .byTruncatingTail
        authorNameLabel.setContentCompressionResistancePriority(UILayoutPriority(749), for: .horizontal)

        // Pinned badge
        pinnedBadge.backgroundColor = Theme.primary.withAlphaComponent(0.15)
        pinnedBadge.layer.cornerRadius = 4

        pinIcon.image = UIImage(systemName: "pin.fill")
        pinIcon.tintColor = Theme.primary
        pinIcon.contentMode = .scaleAspectFit

        pinnedLabel.text = "置顶"
        pinnedLabel.font = .systemFont(ofSize: 11, weight: .medium)
        pinnedLabel.textColor = Theme.primary

        // Date
        dateLabel.font = .systemFont(ofSize: 12)
        dateLabel.textColor = Theme.secondaryText
        dateLabel.numberOfLines = 1
        dateLabel.setContentCompressionResistancePriority(UILayoutPriority(752), for: .horizontal)
        dateLabel.setContentHuggingPriority(.required, for: .horizontal)

        // Floor label
        floorLabel.font = .systemFont(ofSize: 12)
        floorLabel.textColor = Theme.secondaryText
        floorLabel.textAlignment = .right
        floorLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        floorLabel.setContentHuggingPriority(.required, for: .horizontal)

        // Title
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = Theme.titleText
        titleLabel.numberOfLines = 2

        // 正文区：按内容块顺序垂直排列（文字/引用卡片/附件/图片都在原始位置）
        contentStackView.axis = .vertical
        contentStackView.alignment = .fill
        contentStackView.spacing = 8

        // Stats container
        let statConfig = UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        replyIcon.image = UIImage(systemName: "arrowshape.turn.up.left.fill", withConfiguration: statConfig)
        replyIcon.tintColor = Theme.primary
        replyIcon.contentMode = .scaleAspectFit

        replyLabel.font = .systemFont(ofSize: 12, weight: .medium)
        replyLabel.textColor = Theme.primary

        replyCountView.axis = .horizontal
        replyCountView.spacing = 3
        replyCountView.alignment = .center
        replyCountView.isLayoutMarginsRelativeArrangement = true
        replyCountView.layoutMargins = UIEdgeInsets(top: 0, left: 7, bottom: 0, right: 7)
        replyCountView.backgroundColor = Theme.primary.withAlphaComponent(0.10)
        replyCountView.layer.cornerRadius = 10
        replyCountView.clipsToBounds = true
        replyCountView.addArrangedSubview(replyIcon)
        replyCountView.addArrangedSubview(replyLabel)

        viewIcon.image = UIImage(systemName: "eye", withConfiguration: statConfig)
        viewIcon.tintColor = Theme.secondaryText
        viewIcon.contentMode = .scaleAspectFit

        viewLabel.font = .systemFont(ofSize: 12)
        viewLabel.textColor = Theme.secondaryText

        viewCountView.axis = .horizontal
        viewCountView.spacing = 4
        viewCountView.alignment = .center
        viewCountView.addArrangedSubview(viewIcon)
        viewCountView.addArrangedSubview(viewLabel)

        // Reply button
        replyButton.setTitle("回复", for: .normal)
        replyButton.setTitleColor(Theme.primary, for: .normal)
        replyButton.titleLabel?.font = .systemFont(ofSize: 12, weight: .medium)
        replyButton.addTarget(self, action: #selector(replyTapped), for: .touchUpInside)

        // Edit button（仅自己的帖子显示）
        editButton.setTitle("编辑", for: .normal)
        editButton.setTitleColor(Theme.secondaryText, for: .normal)
        editButton.titleLabel?.font = .systemFont(ofSize: 12, weight: .medium)
        editButton.isHidden = true
        editButton.addTarget(self, action: #selector(editTapped), for: .touchUpInside)

        // Add subviews
        contentView.addSubview(replyAccentBar)
        contentView.addSubview(containerView)
        containerView.addSubview(replyHeaderLabel)
        containerView.addSubview(avatarView)
        containerView.addSubview(authorNameLabel)
        containerView.addSubview(pinnedBadge)
        pinnedBadge.addSubview(pinIcon)
        pinnedBadge.addSubview(pinnedLabel)
        containerView.addSubview(dateLabel)
        containerView.addSubview(floorLabel)
        containerView.addSubview(titleLabel)
        containerView.addSubview(contentStackView)
        containerView.addSubview(statsContainer)
        statsContainer.addSubview(replyCountView)
        statsContainer.addSubview(viewCountView)
        containerView.addSubview(replyButton)
        containerView.addSubview(editButton)
        containerView.addSubview(separatorLine)

        setupConstraints()
    }

    private func setupConstraints() {
        avatarView.translatesAutoresizingMaskIntoConstraints = false
        authorNameLabel.translatesAutoresizingMaskIntoConstraints = false
        pinnedBadge.translatesAutoresizingMaskIntoConstraints = false
        pinIcon.translatesAutoresizingMaskIntoConstraints = false
        pinnedLabel.translatesAutoresizingMaskIntoConstraints = false
        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        floorLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentStackView.translatesAutoresizingMaskIntoConstraints = false
        statsContainer.translatesAutoresizingMaskIntoConstraints = false
        replyCountView.translatesAutoresizingMaskIntoConstraints = false
        replyIcon.translatesAutoresizingMaskIntoConstraints = false
        replyLabel.translatesAutoresizingMaskIntoConstraints = false
        viewCountView.translatesAutoresizingMaskIntoConstraints = false
        viewIcon.translatesAutoresizingMaskIntoConstraints = false
        viewLabel.translatesAutoresizingMaskIntoConstraints = false
        replyButton.translatesAutoresizingMaskIntoConstraints = false
        editButton.translatesAutoresizingMaskIntoConstraints = false
        containerView.translatesAutoresizingMaskIntoConstraints = false

        separatorLine.translatesAutoresizingMaskIntoConstraints = false
        replyAccentBar.translatesAutoresizingMaskIntoConstraints = false
        replyHeaderLabel.translatesAutoresizingMaskIntoConstraints = false

        containerLeadingConstraint = containerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)
        containerTrailingConstraint = containerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        containerTopConstraint = containerView.topAnchor.constraint(equalTo: contentView.topAnchor)
        containerBottomConstraint = containerView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        avatarTopNormalConstraint = avatarView.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 10)
        avatarTopReplyConstraint = avatarView.topAnchor.constraint(equalTo: replyHeaderLabel.bottomAnchor, constant: 8)

        NSLayoutConstraint.activate([
            // Container - 全宽扁平；回复楼层时上下留 4pt 间隙、leading 缩进（见 configure）
            containerLeadingConstraint,
            containerTrailingConstraint,
            containerTopConstraint,
            containerBottomConstraint,

            // 回复楼层左侧竖条：贴着回复卡片外侧，贯穿整张卡片高度
            replyAccentBar.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: -10),
            replyAccentBar.topAnchor.constraint(equalTo: containerView.topAnchor),
            replyAccentBar.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            replyAccentBar.widthAnchor.constraint(equalToConstant: 3),

            // 回复提示行：↳ 回复 3楼 @作者
            replyHeaderLabel.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 10),
            replyHeaderLabel.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 12),
            replyHeaderLabel.trailingAnchor.constraint(lessThanOrEqualTo: containerView.trailingAnchor, constant: -12),

            // Avatar
            avatarTopNormalConstraint,
            avatarView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 12),
            avatarView.widthAnchor.constraint(equalToConstant: 34),
            avatarView.heightAnchor.constraint(equalToConstant: 34),

            // Author name（头行左侧）
            authorNameLabel.topAnchor.constraint(equalTo: avatarView.topAnchor, constant: 1),
            authorNameLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 10),

            // Floor label（头行最右）
            floorLabel.centerYAnchor.constraint(equalTo: authorNameLabel.centerYAnchor),
            floorLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -12),

            // Date（紧跟作者名之后，同一行）
            dateLabel.firstBaselineAnchor.constraint(equalTo: authorNameLabel.firstBaselineAnchor),
            dateLabel.leadingAnchor.constraint(equalTo: authorNameLabel.trailingAnchor, constant: 6),
            dateLabel.trailingAnchor.constraint(lessThanOrEqualTo: pinnedBadge.leadingAnchor, constant: -4),

            // Pinned badge
            pinnedBadge.centerYAnchor.constraint(equalTo: authorNameLabel.centerYAnchor),
            pinnedBadge.leadingAnchor.constraint(equalTo: dateLabel.trailingAnchor, constant: 6),
            pinnedBadge.trailingAnchor.constraint(lessThanOrEqualTo: floorLabel.leadingAnchor, constant: -6),
            pinnedBadge.heightAnchor.constraint(equalToConstant: 18),

            pinIcon.leadingAnchor.constraint(equalTo: pinnedBadge.leadingAnchor, constant: 5),
            pinIcon.centerYAnchor.constraint(equalTo: pinnedBadge.centerYAnchor),
            pinIcon.widthAnchor.constraint(equalToConstant: 10),
            pinIcon.heightAnchor.constraint(equalToConstant: 10),

            pinnedLabel.leadingAnchor.constraint(equalTo: pinIcon.trailingAnchor, constant: 2),
            pinnedLabel.trailingAnchor.constraint(equalTo: pinnedBadge.trailingAnchor, constant: -5),
            pinnedLabel.centerYAnchor.constraint(equalTo: pinnedBadge.centerYAnchor),

            // Title - below avatar
            titleLabel.topAnchor.constraint(equalTo: avatarView.bottomAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -12),

            // Content - below title
            contentStackView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            contentStackView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 12),
            contentStackView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -12),

            // Stats container - below content
            statsContainer.topAnchor.constraint(equalTo: contentStackView.bottomAnchor, constant: 6),
            statsContainer.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 12),
            statsContainer.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -12),
            statsContainer.heightAnchor.constraint(equalToConstant: 20),

            replyCountView.leadingAnchor.constraint(equalTo: statsContainer.leadingAnchor),
            replyCountView.centerYAnchor.constraint(equalTo: statsContainer.centerYAnchor),
            replyCountView.heightAnchor.constraint(equalToConstant: 20),

            replyIcon.widthAnchor.constraint(equalToConstant: 12),
            replyIcon.heightAnchor.constraint(equalToConstant: 12),

            viewCountView.leadingAnchor.constraint(equalTo: replyCountView.trailingAnchor, constant: 10),
            viewCountView.centerYAnchor.constraint(equalTo: statsContainer.centerYAnchor),

            viewIcon.widthAnchor.constraint(equalToConstant: 12),
            viewIcon.heightAnchor.constraint(equalToConstant: 12),

            // Reply button
            replyButton.trailingAnchor.constraint(equalTo: statsContainer.trailingAnchor),
            replyButton.centerYAnchor.constraint(equalTo: statsContainer.centerYAnchor),

            // Edit button（回复按钮左侧）
            editButton.trailingAnchor.constraint(equalTo: replyButton.leadingAnchor, constant: -12),
            editButton.centerYAnchor.constraint(equalTo: statsContainer.centerYAnchor),

            // Bottom spacing（原图片区已内联，底部由 statsContainer 决定）
            statsContainer.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -10),

            // Hairline separator
            separatorLine.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 12),
            separatorLine.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: 0),
            separatorLine.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: 0),
            separatorLine.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale)
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        resetContentStack()
        currentPost = nil
        avatarView.sd_cancelCurrentImageLoad()
        avatarView.image = UIImage(systemName: "person.circle.fill")
        titleLabel.text = nil
    }

    private func resetContentStack() {
        for imgView in imageViews {
            imgView.sd_cancelCurrentImageLoad()
        }
        imageViews.removeAll()
        imageHeightConstraints.removeAll()
        currentImageURLs.removeAll()
        currentFullImageURLs.removeAll()
        for view in contentStackView.arrangedSubviews {
            contentStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    func configure(with post: ForumPost, reply: ThreadReplyInfo? = nil, replyCount: Int = 0, highlighted: Bool = false) {
        currentPost = post
        resetContentStack()
        applyReplyStyle(reply)

        if highlighted {
            containerView.backgroundColor = Theme.primary.withAlphaComponent(0.16)
        }

        authorNameLabel.text = post.author

        // Floor label
        floorLabel.text = "#\(post.floorNumber)楼"

        // Title
        let title = post.title ?? ""
        titleLabel.text = title.isEmpty ? "" : title
        titleLabel.isHidden = title.isEmpty

        // 兼容旧解析器带出的 "发表于" 前缀，只保留时间本身
        dateLabel.text = post.postDate
            .replacingOccurrences(of: "发表于", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 当前单元格内图片的可用宽度（回复卡片缩进后不能按屏幕宽度算，否则图片会被压窄或溢出）
        let replyIndent: CGFloat
        if let reply = reply {
            let level = max(1, min(reply.depth, 2))
            replyIndent = 20 + CGFloat(level - 1) * 12 + 10
        } else {
            replyIndent = 0
        }
        currentAvailableImageWidth = max(120, UIScreen.main.bounds.width - replyIndent - 24)

        // Content：按块顺序内联渲染文字/引用/附件/图片；没有富内容块时走旧的纯文本格式化
        if let blocks = post.blocks, !blocks.isEmpty {
            let visibleBlocks: [ContentBlock]
            if let reply = reply {
                // 已经挂到目标楼层下面并在顶部显示「↳ 回复 N楼」，正文里重复的跳楼标记就去掉；引用块保留作上下文
                visibleBlocks = blocks.filter { block in
                    if case .goToFloor(_, _, let targetPid, _, _) = block,
                       let raw = targetPid, Int(raw) == reply.targetPid {
                        return false
                    }
                    return true
                }
            } else {
                visibleBlocks = blocks
            }
            renderBlocks(visibleBlocks)
        } else {
            setFormattedContent(post.content)
            for imageURL in post.images where !imageURL.isEmpty {
                appendImageView(displayURL: imageURL, fullURL: imageURL)
            }
        }

        // 编辑时间/楼层状态（如「本帖最后由 xxx 于 2026-8-8 10:09 编辑」）
        if let status = post.postStatus?.trimmingCharacters(in: .whitespacesAndNewlines), !status.isEmpty {
            let statusLabel = UILabel()
            statusLabel.font = .italicSystemFont(ofSize: 12)
            statusLabel.textColor = Theme.secondaryText
            statusLabel.numberOfLines = 0
            statusLabel.text = status
            if let last = contentStackView.arrangedSubviews.last {
                contentStackView.setCustomSpacing(6, after: last)
            }
            contentStackView.addArrangedSubview(statusLabel)
        }

        // Hide pinned badge by default
        pinnedBadge.isHidden = true

        // Stats：左下角仅在有回复时显示「回复数」（挂在本楼下的回复总数），帖子页没有单楼浏览量，不再显示眼睛+0
        replyLabel.text = "\(replyCount)"
        replyCountView.isHidden = replyCount <= 0
        viewCountView.isHidden = true

        // 自己的楼层才显示「编辑」（作者 uid 未知时登录用户也显示，由服务端鉴权）
        let myUid = LoginManager.shared.uid
        let canEdit = LoginManager.shared.isLoggedIn && (post.authorUid == 0 || post.authorUid == myUid)
        editButton.isHidden = !canEdit

        // Load avatar image
        if let avatarURLString = post.authorAvatar, let avatarURL = URL(string: avatarURLString) {
            avatarView.sd_setImage(with: avatarURL, placeholderImage: UIImage(systemName: "person.circle.fill"))
        } else {
            avatarView.image = UIImage(systemName: "person.circle.fill")
        }
    }

    func configure(with thread: ForumThread) {
        currentPost = nil
        resetContentStack()
        applyReplyStyle(nil)
        authorNameLabel.text = thread.author
        dateLabel.text = thread.lastPostDate
        titleLabel.text = thread.title
        titleLabel.isHidden = false

        replyLabel.text = "\(thread.replyCount)"
        replyCountView.isHidden = thread.replyCount <= 0
        viewCountView.isHidden = true

        avatarView.image = UIImage(systemName: "person.circle.fill")
        pinnedBadge.isHidden = true
    }

    // MARK: - 内容块内联渲染

    private func renderBlocks(_ blocks: [ContentBlock]) {
        let imagePairs = BlockContentRenderer.imagePairs(from: blocks)
        var imageIndex = 0
        for block in blocks {
            switch block {
            case .image:
                guard imageIndex < imagePairs.count else { continue }
                let pair = imagePairs[imageIndex]
                appendImageView(displayURL: pair.display, fullURL: pair.full)
                imageIndex += 1
            case .quote(let authorAndTime, _, let contentText, _, _):
                let quoteView = QuoteCardView()
                quoteView.configure(authorAndTime: authorAndTime, contentText: contentText)
                contentStackView.addArrangedSubview(quoteView)
            default:
                let attributed = BlockContentRenderer.render([block])
                guard attributed.length > 0 else { continue }
                let label = makeContentLabel(attributed: attributed)
                contentStackView.addArrangedSubview(label)
            }
        }
    }

    private func makeContentLabel(attributed: NSAttributedString) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.attributedText = attributed
        label.isUserInteractionEnabled = true
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        let tap = UITapGestureRecognizer(target: self, action: #selector(contentTextTapped(_:)))
        tap.cancelsTouchesInView = false
        label.addGestureRecognizer(tap)
        return label
    }

    /// 兼容旧解析器（无 blocks）：正文按纯文本格式化显示。
    func setFormattedContent(_ content: String) {
        let formatted = ContentFormatter.format(content)
        guard formatted.length > 0 else { return }
        contentStackView.addArrangedSubview(makeContentLabel(attributed: formatted))
    }

    private func appendImageView(displayURL: String, fullURL: String) {
        guard !displayURL.isEmpty else { return }
        let index = currentImageURLs.count
        let imageView = UIImageView()
        // aspectFit：按原图比例完整显示，不裁切；宽度铺满正文区
        imageView.contentMode = .scaleAspectFit
        imageView.backgroundColor = Theme.muted
        imageView.layer.cornerRadius = 8
        imageView.clipsToBounds = true
        imageView.isUserInteractionEnabled = true
        imageView.tag = index
        imageView.translatesAutoresizingMaskIntoConstraints = false

        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(imageTapped(_:)))
        imageView.addGestureRecognizer(tapGesture)

        // 未加载完前先占位；加载完成后按原图比例更新高度，宽度始终铺满（不再被 520pt 高度上限压窄）
        let initialHeight: CGFloat = 200
        let heightConstraint = imageView.heightAnchor.constraint(equalToConstant: initialHeight)
        heightConstraint.isActive = true
        imageHeightConstraints.append(heightConstraint)

        currentImageURLs.append(displayURL)
        currentFullImageURLs.append(fullURL)
        imageViews.append(imageView)
        contentStackView.addArrangedSubview(imageView)

        let postPid = currentPost?.pid
        let availableWidth = currentAvailableImageWidth
        imageView.loadForumImage(from: displayURL, placeholder: nil) { [weak self, weak imageView] image, error in
            guard let self = self, let imageView = imageView else { return }
            if error != nil {
                imageView.backgroundColor = Theme.muted
                return
            }
            guard let image = image, image.size.width > 0, image.size.height > 0 else { return }
            // cell 已被复用为别的帖子时不要改高度
            guard self.currentPost?.pid == postPid,
                  index < self.currentImageURLs.count,
                  self.currentImageURLs[index] == displayURL else { return }
            let ratio = image.size.height / image.size.width
            let targetHeight = min(max(80, availableWidth * ratio), 2400)
            if abs(heightConstraint.constant - targetHeight) > 1 {
                heightConstraint.constant = targetHeight
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.delegate?.postCellDidUpdateLayout(self)
                }
            }
        }
    }

    private func applyReplyStyle(_ reply: ThreadReplyInfo?) {
        guard let reply = reply else {
            avatarTopReplyConstraint.isActive = false
            avatarTopNormalConstraint.isActive = true
            containerLeadingConstraint.constant = 0
            containerTrailingConstraint.constant = 0
            containerTopConstraint.constant = 0
            containerBottomConstraint.constant = 0
            replyHeaderLabel.isHidden = true
            replyHeaderLabel.text = nil
            replyAccentBar.isHidden = true
            containerView.backgroundColor = .clear
            containerView.layer.cornerRadius = 0
            containerView.layer.borderWidth = 0
            containerView.layer.masksToBounds = false
            return
        }

        // 缩进：一级回复缩进 20，二级及更深缩进 32（最多按两级算）
        let level = max(1, min(reply.depth, 2))
        containerLeadingConstraint.constant = 20 + CGFloat(level - 1) * 12
        containerTrailingConstraint.constant = -10
        containerTopConstraint.constant = 4
        containerBottomConstraint.constant = -4

        avatarTopNormalConstraint.isActive = false
        avatarTopReplyConstraint.isActive = true

        replyHeaderLabel.text = "↳ 回复 \(reply.targetFloor)楼 @\(reply.targetAuthor)"
        replyHeaderLabel.isHidden = false
        replyAccentBar.isHidden = false

        containerView.backgroundColor = Theme.card
        containerView.layer.cornerRadius = 10
        containerView.layer.masksToBounds = true
        Theme.applyBorder(containerView, color: Theme.primary.withAlphaComponent(0.18), width: 0.5)
    }

    // MARK: - 正文链接点击

    @objc private func contentTextTapped(_ gesture: UITapGestureRecognizer) {
        guard let label = gesture.view as? UILabel,
              let attributed = label.attributedText, attributed.length > 0 else { return }
        let point = gesture.location(in: label)
        let storage = NSTextStorage(attributedString: attributed)
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: label.bounds.size)
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = 0
        container.lineBreakMode = .byWordWrapping
        layoutManager.addTextContainer(container)
        layoutManager.ensureLayout(for: container)

        let usedRect = layoutManager.usedRect(for: container)
        guard usedRect.contains(point) else { return }
        let charIndex = layoutManager.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        guard charIndex < attributed.length else { return }
        // 确认点击位置确实落在该字符字形附近（行尾空白不算）
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: charIndex)
        let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: container)
        guard glyphRect.insetBy(dx: -6, dy: -6).contains(point) else { return }

        guard let value = attributed.attribute(.link, at: charIndex, effectiveRange: nil) else { return }
        var url: URL?
        if let u = value as? URL {
            url = u
        } else if let s = value as? String {
            url = Self.resolveLinkURL(s)
        }
        guard let target = url else { return }
        openLink(target)
    }

    private static func resolveLinkURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "&amp;", with: "&")
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("//") { s = "https:" + s }
        if let u = URL(string: s), u.scheme != nil { return u }
        let base = URL(string: "https://www.4d4y.com/forum/")
        return URL(string: s, relativeTo: base)?.absoluteURL
    }

    private func openLink(_ url: URL) {
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "http" || scheme == "https" {
            guard let top = UIApplication.shared.topMostViewController() else { return }
            let safari = SFSafariViewController(url: url)
            top.present(safari, animated: true)
        } else {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
    }

    @objc private func replyTapped() {
        guard let post = currentPost else { return }
        delegate?.postCellDidTapReply(self, post: post)
    }

    @objc private func editTapped() {
        guard let post = currentPost else { return }
        delegate?.postCellDidTapEdit(self, post: post)
    }

    @objc private func imageTapped(_ gesture: UITapGestureRecognizer) {
        guard let imageView = gesture.view as? UIImageView else { return }
        let tappedIndex = imageView.tag

        // Get the image URL for full resolution loading
        if tappedIndex < currentImageURLs.count {
            let fullURL = tappedIndex < currentFullImageURLs.count ? currentFullImageURLs[tappedIndex] : currentImageURLs[tappedIndex]
            showFullScreenImage(withURL: fullURL, placeholder: imageView.image)
        } else if let image = imageView.image {
            // Fallback to thumbnail
            showFullScreenImage(image)
        }
    }

    private func showFullScreenImage(withURL url: String, placeholder: UIImage?) {
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let window = windowScene.windows.first else { return }

        let fullScreenVC = FullScreenImageViewController(imageURL: url)
        fullScreenVC.modalPresentationStyle = .fullScreen
        window.rootViewController?.present(fullScreenVC, animated: true)
    }

    private func showFullScreenImage(_ image: UIImage) {
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let window = windowScene.windows.first else { return }

        let fullScreenVC = FullScreenImageViewController(image: image)
        fullScreenVC.modalPresentationStyle = .fullScreen
        window.rootViewController?.present(fullScreenVC, animated: true)
    }
}
