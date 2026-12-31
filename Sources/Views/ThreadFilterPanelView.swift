import UIKit

/// 版块列表的筛选/排序条件（对照 Discuz forumdisplay 参数）。
struct ThreadListFilter: Equatable {
    enum Content: String, CaseIterable {
        case all
        case digest
        case stick

        var title: String {
            switch self {
            case .all: return "全部"
            case .digest: return "精华"
            case .stick: return "置顶"
            }
        }
    }

    enum TimeRange: String, CaseIterable {
        case all
        case day
        case twoDays
        case week
        case month
        case quarter

        var title: String {
            switch self {
            case .all: return "不限"
            case .day: return "一天"
            case .twoDays: return "两天"
            case .week: return "周"
            case .month: return "月"
            case .quarter: return "季"
            }
        }

        /// Discuz dateline 参数，单位秒；nil 表示不限时间
        var seconds: Int? {
            switch self {
            case .all: return nil
            case .day: return 86400
            case .twoDays: return 2 * 86400
            case .week: return 7 * 86400
            case .month: return 30 * 86400
            case .quarter: return 90 * 86400
            }
        }
    }

    enum Sort: String, CaseIterable {
        case heats
        case dateline
        case replies
        case views
        case lastpost

        var title: String {
            switch self {
            case .heats: return "热门"
            case .dateline: return "发帖"
            case .replies: return "回复数"
            case .views: return "查看数"
            case .lastpost: return "回帖"
            }
        }

        var orderby: String { rawValue }
    }

    var typeid: Int = 0
    var content: Content = .all
    var timeRange: TimeRange = .all
    var sort: Sort = .lastpost
    var ascending: Bool = false

    var isDefault: Bool {
        typeid == 0 && content == .all && timeRange == .all && sort == .lastpost && !ascending
    }

    var contentFilter: String? {
        switch content {
        case .all: return nil
        case .digest: return "digest"
        case .stick: return "stick"
        }
    }
}

/// 点击首页顶部版块名后展开的筛选/排序面板（分类、过滤、范围、排序、重置/确定）。
final class ThreadFilterPanelView: UIView {

    var onApply: ((ThreadListFilter) -> Void)?

    private let contentStack = UIStackView()
    private let categoryScroll = UIScrollView()
    private let categoryStack = UIStackView()

    private var forum: Forum?
    private var draft = ThreadListFilter()

    private var contentButtons: [UIButton] = []
    private var rangeButtons: [UIButton] = []
    private var sortButtons: [UIButton] = []
    private var categoryButtons: [UIButton] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = Theme.card
        layer.cornerRadius = 12
        layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 4)
        Theme.applyBorder(self, width: 0.5)

        contentStack.axis = .vertical
        contentStack.spacing = 10
        contentStack.isLayoutMarginsRelativeArrangement = true
        contentStack.layoutMargins = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        addSubview(contentStack)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: topAnchor),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        // 分类（横向滚动）
        categoryScroll.showsHorizontalScrollIndicator = false
        categoryScroll.showsVerticalScrollIndicator = false
        categoryStack.axis = .horizontal
        categoryStack.spacing = 6
        categoryStack.alignment = .center
        categoryScroll.addSubview(categoryStack)
        categoryStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            categoryStack.topAnchor.constraint(equalTo: categoryScroll.contentLayoutGuide.topAnchor),
            categoryStack.bottomAnchor.constraint(equalTo: categoryScroll.contentLayoutGuide.bottomAnchor),
            categoryStack.leadingAnchor.constraint(equalTo: categoryScroll.contentLayoutGuide.leadingAnchor),
            categoryStack.trailingAnchor.constraint(equalTo: categoryScroll.contentLayoutGuide.trailingAnchor),
            categoryStack.heightAnchor.constraint(equalTo: categoryScroll.frameLayoutGuide.heightAnchor),
            categoryScroll.heightAnchor.constraint(equalToConstant: 32)
        ])
        // 分类行没有单独的行标题：第一个「分类」胶囊即全部/默认分类
        contentStack.addArrangedSubview(categoryScroll)

        // 过滤：全部 / 精华 / 置顶
        contentButtons = ThreadListFilter.Content.allCases.map { content in
            let button = makeSegmentButton(title: content.title)
            button.addAction(UIAction { [weak self] _ in
                self?.draft.content = content
                self?.refreshSelection()
            }, for: .touchUpInside)
            return button
        }
        contentStack.addArrangedSubview(makeRow(title: "过滤", content: makeSegmentStack(contentButtons)))

        // 范围：一天 / 两天 / 周 / 月 / 季（不显示「不限」，再次点击已选中的范围可取消）
        let selectableRanges: [ThreadListFilter.TimeRange] = [.day, .twoDays, .week, .month, .quarter]
        rangeButtons = selectableRanges.map { range in
            let button = makeSegmentButton(title: range.title)
            button.addAction(UIAction { [weak self] _ in
                guard let self = self else { return }
                self.draft.timeRange = (self.draft.timeRange == range) ? .all : range
                self.refreshSelection()
            }, for: .touchUpInside)
            return button
        }
        contentStack.addArrangedSubview(makeRow(title: "范围", content: makeSegmentStack(rangeButtons)))

        // 排序：热门 / 发帖 / 回复数 / 查看数 / 回帖；点击已选中的排序切换升/降序
        sortButtons = ThreadListFilter.Sort.allCases.map { sort in
            let button = makeSegmentButton(title: sort.title)
            button.addAction(UIAction { [weak self] _ in
                guard let self = self else { return }
                if self.draft.sort == sort {
                    self.draft.ascending.toggle()
                } else {
                    self.draft.sort = sort
                    self.draft.ascending = false
                }
                self.refreshSelection()
            }, for: .touchUpInside)
            return button
        }
        contentStack.addArrangedSubview(makeRow(title: "排序", content: makeSegmentStack(sortButtons)))

        // 重置 / 确定
        let resetButton = makeActionButton(title: "重置")
        resetButton.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.draft = ThreadListFilter()
            self.refreshSelection()
            self.onApply?(self.draft)
        }, for: .touchUpInside)
        let confirmButton = makeActionButton(title: "确定")
        confirmButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        confirmButton.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.onApply?(self.draft)
        }, for: .touchUpInside)
        let actions = UIStackView(arrangedSubviews: [resetButton, confirmButton])
        actions.axis = .horizontal
        actions.spacing = 10
        actions.distribution = .fillEqually
        actions.heightAnchor.constraint(equalToConstant: 36).isActive = true
        contentStack.addArrangedSubview(actions)
    }

    /// 当前版块或已应用条件变化时刷新面板
    func configure(forum: Forum, filter: ThreadListFilter) {
        self.forum = forum
        self.draft = filter
        rebuildCategoryButtons()
        refreshSelection()
    }

    private func rebuildCategoryButtons() {
        categoryStack.arrangedSubviews.forEach { view in
            categoryStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        categoryButtons.removeAll()

        let options: [ForumManager.TypeidOption]
        if let forum = forum {
            options = ForumManager.shared.getTypeidOptions(for: forum.fid)
        } else {
            options = [ForumManager.TypeidOption(id: 0, name: "分类")]
        }
        for option in options {
            let button = makeChipButton(title: option.name)
            button.tag = option.id
            button.addAction(UIAction { [weak self] _ in
                self?.draft.typeid = option.id
                self?.refreshSelection()
            }, for: .touchUpInside)
            categoryStack.addArrangedSubview(button)
            categoryButtons.append(button)
        }
    }

    private func refreshSelection() {
        for (index, button) in categoryButtons.enumerated() {
            let selected = (index == 0 && draft.typeid == 0) || button.tag == draft.typeid
            let title = button.title(for: .normal) ?? ""
            styleButton(button, selected: selected, title: title, compact: true)
        }

        let contents = ThreadListFilter.Content.allCases
        for (index, button) in contentButtons.enumerated() where index < contents.count {
            let selected = contents[index] == draft.content
            styleButton(button, selected: selected, title: contents[index].title, compact: false)
        }

        let ranges: [ThreadListFilter.TimeRange] = [.day, .twoDays, .week, .month, .quarter]
        for (index, button) in rangeButtons.enumerated() where index < ranges.count {
            let range = ranges[index]
            let selected = draft.timeRange == range
            styleButton(button, selected: selected, title: range.title, compact: false)
        }

        let sorts = ThreadListFilter.Sort.allCases
        for (index, button) in sortButtons.enumerated() where index < sorts.count {
            let sort = sorts[index]
            let selected = draft.sort == sort
            let title = sort.title + (selected ? (draft.ascending ? " ↑" : " ↓") : "")
            styleButton(button, selected: selected, title: title, compact: false)
        }
    }

    private func styleButton(_ button: UIButton, selected: Bool, title: String, compact: Bool) {
        button.setTitle(title, for: .normal)
        button.backgroundColor = selected ? Theme.muted : .clear
        button.setTitleColor(selected ? Theme.foreground : Theme.secondaryText, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: compact ? 13 : 12, weight: selected ? .semibold : .regular)
    }

    private func makeRow(title: String, content: UIView) -> UIStackView {
        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = Theme.secondaryText
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.widthAnchor.constraint(equalToConstant: 34).isActive = true

        let row = UIStackView(arrangedSubviews: [label, content])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        return row
    }

    private func makeSegmentStack(_ buttons: [UIButton]) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: buttons)
        stack.axis = .horizontal
        stack.spacing = 6
        stack.distribution = .fillEqually
        stack.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return stack
    }

    private func makeChipButton(title: String) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 13)
        button.contentEdgeInsets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
        button.layer.cornerRadius = 6
        button.heightAnchor.constraint(equalToConstant: 30).isActive = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    private func makeSegmentButton(title: String) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 12)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.8
        button.layer.cornerRadius = 6
        Theme.applyBorder(button, width: 0.5)
        return button
    }

    private func makeActionButton(title: String) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.setTitleColor(Theme.foreground, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        button.layer.cornerRadius = 6
        Theme.applyBorder(button, color: Theme.border, width: 1)
        return button
    }
}
