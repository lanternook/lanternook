import UIKit

/// 阅读设置：调整帖子正文的字体大小与行距，并提供实时预览。
class SettingsViewController: UIViewController {

    private let scrollView = UIScrollView()
    private let contentView = UIView()

    // 预览
    private let previewCard = UIView()
    private let previewLabel = UILabel()

    // 字体大小
    private let fontSizeValueLabel = UILabel()
    private let fontSizeSlider = UISlider()

    // 行距
    private let lineSpacingValueLabel = UILabel()
    private let lineSpacingSlider = UISlider()

    // 帖子预加载
    private let prefetchSwitch = UISwitch()

    // 列表显示预览图
    private let previewSwitch = UISwitch()

    // 允许移动网络预加载
    private let cellularPrefetchSwitch = UISwitch()
    private let cacheSizeLabel = UILabel()

    // 列表过滤：屏蔽置顶贴 / 广告贴
    private let hideStickySwitch = UISwitch()
    private let hideAdSwitch = UISwitch()

    // 外观
    private let followSystemSwitch = UISwitch()
    private let darkModeSwitch = UISwitch()

    private let previewText = """
    这是帖子正文的预览效果。
    调整下方的字体大小和行距，即可实时看到阅读时的显示效果。
    Sample preview text for font size and line spacing.
    """

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        loadCurrentValues()
        updatePreview()
        refreshCacheSize()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshAppearanceControls()
        cellularPrefetchSwitch.isOn = PrefetchManager.shared.allowsCellularPrefetch
        refreshListFilterControls()
        refreshCacheSize()
    }

    private func setupUI() {
        title = "设置"
        view.backgroundColor = Theme.background

        // 恢复默认按钮
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "恢复默认",
            style: .plain,
            target: self,
            action: #selector(resetTapped)
        )

        view.addSubview(scrollView)
        scrollView.addSubview(contentView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentView.topAnchor.constraint(equalTo: scrollView.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            contentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor)
        ])

        // 预览卡片
        previewCard.backgroundColor = Theme.card
        previewCard.layer.cornerRadius = 12
        Theme.applyBorder(previewCard)
        previewCard.layer.borderWidth = 1
        contentView.addSubview(previewCard)

        previewLabel.numberOfLines = 0
        previewLabel.textColor = Theme.bodyText
        previewCard.addSubview(previewLabel)

        // 字体大小行
        let fontSizeTitle = makeSectionTitle("字体大小")
        fontSizeValueLabel.font = .systemFont(ofSize: 14, weight: .medium)
        fontSizeValueLabel.textColor = Theme.primary
        fontSizeValueLabel.textAlignment = .right

        fontSizeSlider.minimumValue = Float(ReadingSettings.minFontSize)
        fontSizeSlider.maximumValue = Float(ReadingSettings.maxFontSize)
        fontSizeSlider.tintColor = Theme.primary
        fontSizeSlider.addTarget(self, action: #selector(fontSizeChanged), for: .valueChanged)

        // 行距行
        let lineSpacingTitle = makeSectionTitle("行距")
        lineSpacingValueLabel.font = .systemFont(ofSize: 14, weight: .medium)
        lineSpacingValueLabel.textColor = Theme.primary
        lineSpacingValueLabel.textAlignment = .right

        lineSpacingSlider.minimumValue = Float(ReadingSettings.minLineSpacing)
        lineSpacingSlider.maximumValue = Float(ReadingSettings.maxLineSpacing)
        lineSpacingSlider.tintColor = Theme.primary
        lineSpacingSlider.addTarget(self, action: #selector(lineSpacingChanged), for: .valueChanged)

        // 布局：把标题+数值放一排，滑杆放下一排
        let fontSizeHeader = makeHeaderRow(title: fontSizeTitle, value: fontSizeValueLabel)
        let lineSpacingHeader = makeHeaderRow(title: lineSpacingTitle, value: lineSpacingValueLabel)

        // 帖子预加载开关
        let prefetchTitle = makeSectionTitle("帖子预加载")
        prefetchSwitch.isOn = PrefetchManager.shared.isEnabled
        prefetchSwitch.onTintColor = Theme.primary
        prefetchSwitch.addTarget(self, action: #selector(prefetchSwitchChanged), for: .valueChanged)

        let prefetchHeader = UIStackView(arrangedSubviews: [prefetchTitle, prefetchSwitch])
        prefetchHeader.axis = .horizontal
        prefetchHeader.alignment = .center
        prefetchHeader.distribution = .equalSpacing

        let prefetchCaption = UILabel()
        prefetchCaption.text = "列表停止滚动后后台预读屏内最多 8 个帖子的首楼（缓存 30 分钟，带 ⚡ 标记），点开秒开；顺带预取首楼少量缩略图。省电模式、低数据模式或计费网络下自动暂停。"
        prefetchCaption.font = .systemFont(ofSize: 12)
        prefetchCaption.textColor = Theme.secondaryText
        prefetchCaption.numberOfLines = 0

        let prefetchSection = UIStackView(arrangedSubviews: [prefetchHeader, prefetchCaption])
        prefetchSection.axis = .vertical
        prefetchSection.spacing = 6

        // 列表显示预览图开关
        let previewTitle = makeSectionTitle("显示预览图")
        previewSwitch.isOn = PrefetchManager.shared.showPreviewImages
        previewSwitch.onTintColor = Theme.primary
        previewSwitch.addTarget(self, action: #selector(previewSwitchChanged), for: .valueChanged)

        let previewHeader = UIStackView(arrangedSubviews: [previewTitle, previewSwitch])
        previewHeader.axis = .horizontal
        previewHeader.alignment = .center
        previewHeader.distribution = .equalSpacing

        let previewCaption = UILabel()
        previewCaption.text = "在帖子列表的标题下方显示预取到的缩略图，预览部分帖子内容。关闭后保持纯文字简洁列表（帖子预加载仍会进行，进帖依然秒开）。"
        previewCaption.font = .systemFont(ofSize: 12)
        previewCaption.textColor = Theme.secondaryText
        previewCaption.numberOfLines = 0

        let previewSection = UIStackView(arrangedSubviews: [previewHeader, previewCaption])
        previewSection.axis = .vertical
        previewSection.spacing = 6

        // 列表过滤：屏蔽置顶贴 / 广告贴
        let hideStickyTitle = makeSectionTitle("屏蔽置顶贴")
        hideStickySwitch.onTintColor = Theme.primary
        hideStickySwitch.addTarget(self, action: #selector(hideStickySwitchChanged), for: .valueChanged)
        let hideStickyHeader = UIStackView(arrangedSubviews: [hideStickyTitle, hideStickySwitch])
        hideStickyHeader.axis = .horizontal
        hideStickyHeader.alignment = .center
        hideStickyHeader.distribution = .equalSpacing

        let hideAdTitle = makeSectionTitle("屏蔽广告贴")
        hideAdSwitch.onTintColor = Theme.primary
        hideAdSwitch.addTarget(self, action: #selector(hideAdSwitchChanged), for: .valueChanged)
        let hideAdHeader = UIStackView(arrangedSubviews: [hideAdTitle, hideAdSwitch])
        hideAdHeader.axis = .horizontal
        hideAdHeader.alignment = .center
        hideAdHeader.distribution = .equalSpacing

        let filterCaption = UILabel()
        filterCaption.text = "开启后，版块帖子列表会隐藏对应帖子；设置立即生效，不影响直接搜索或收藏打开帖子。"
        filterCaption.font = .systemFont(ofSize: 12)
        filterCaption.textColor = Theme.secondaryText
        filterCaption.numberOfLines = 0

        let filterSection = UIStackView(arrangedSubviews: [hideStickyHeader, hideAdHeader, filterCaption])
        filterSection.axis = .vertical
        filterSection.spacing = 10

        // 允许移动网络预加载
        let cellularTitle = makeSectionTitle("允许移动网络预加载")
        cellularPrefetchSwitch.isOn = PrefetchManager.shared.allowsCellularPrefetch
        cellularPrefetchSwitch.onTintColor = Theme.primary
        cellularPrefetchSwitch.addTarget(self, action: #selector(cellularPrefetchSwitchChanged), for: .valueChanged)

        let cellularHeader = UIStackView(arrangedSubviews: [cellularTitle, cellularPrefetchSwitch])
        cellularHeader.axis = .horizontal
        cellularHeader.alignment = .center
        cellularHeader.distribution = .equalSpacing

        let cellularCaption = UILabel()
        cellularCaption.text = "默认仅在 Wi-Fi 下预加载；开启后使用蜂窝移动网络或热点时也会后台预读帖子（省电模式、低数据模式仍会自动暂停）。"
        cellularCaption.font = .systemFont(ofSize: 12)
        cellularCaption.textColor = Theme.secondaryText
        cellularCaption.numberOfLines = 0

        let cellularSection = UIStackView(arrangedSubviews: [cellularHeader, cellularCaption])
        cellularSection.axis = .vertical
        cellularSection.spacing = 6

        // 清理缓存
        let cacheButton = UIButton(type: .system)
        cacheButton.setTitle("清理缓存", for: .normal)
        cacheButton.setTitleColor(Theme.titleText, for: .normal)
        cacheButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        cacheButton.contentHorizontalAlignment = .left
        cacheButton.addTarget(self, action: #selector(clearCacheTapped), for: .touchUpInside)
        cacheButton.translatesAutoresizingMaskIntoConstraints = false
        cacheButton.heightAnchor.constraint(equalToConstant: 44).isActive = true

        cacheSizeLabel.font = .systemFont(ofSize: 13)
        cacheSizeLabel.textColor = Theme.secondaryText
        cacheSizeLabel.textAlignment = .right
        cacheSizeLabel.text = "计算中…"
        cacheSizeLabel.translatesAutoresizingMaskIntoConstraints = false
        cacheButton.addSubview(cacheSizeLabel)

        let cacheChevron = UILabel()
        cacheChevron.text = "›"
        cacheChevron.font = .systemFont(ofSize: 18)
        cacheChevron.textColor = Theme.secondaryText
        cacheChevron.translatesAutoresizingMaskIntoConstraints = false
        cacheButton.addSubview(cacheChevron)

        NSLayoutConstraint.activate([
            cacheChevron.centerYAnchor.constraint(equalTo: cacheButton.centerYAnchor),
            cacheChevron.trailingAnchor.constraint(equalTo: cacheButton.trailingAnchor, constant: -4),
            cacheSizeLabel.centerYAnchor.constraint(equalTo: cacheButton.centerYAnchor),
            cacheSizeLabel.trailingAnchor.constraint(equalTo: cacheChevron.leadingAnchor, constant: -4)
        ])

        let cacheCaption = UILabel()
        cacheCaption.text = "清除已缓存的帖子内容、图片和网页缓存，不影响登录状态、收藏和历史记录。"
        cacheCaption.font = .systemFont(ofSize: 12)
        cacheCaption.textColor = Theme.secondaryText
        cacheCaption.numberOfLines = 0

        let cacheSection = UIStackView(arrangedSubviews: [cacheButton, cacheCaption])
        cacheSection.axis = .vertical
        cacheSection.spacing = 6

        // 底部版本号
        let versionLabel = UILabel()
        versionLabel.text = "版本号 1.08"
        versionLabel.font = .systemFont(ofSize: 12)
        versionLabel.textColor = Theme.secondaryText
        versionLabel.textAlignment = .center

        // 外观：跟随系统 / 夜间模式
        let followTitle = makeSectionTitle("跟随系统外观")
        followSystemSwitch.onTintColor = Theme.primary
        followSystemSwitch.addTarget(self, action: #selector(followSystemChanged), for: .valueChanged)
        let followHeader = UIStackView(arrangedSubviews: [followTitle, followSystemSwitch])
        followHeader.axis = .horizontal
        followHeader.alignment = .center
        followHeader.distribution = .equalSpacing

        let darkTitle = makeSectionTitle("夜间模式")
        darkModeSwitch.onTintColor = Theme.primary
        darkModeSwitch.addTarget(self, action: #selector(darkModeChanged), for: .valueChanged)
        let darkHeader = UIStackView(arrangedSubviews: [darkTitle, darkModeSwitch])
        darkHeader.axis = .horizontal
        darkHeader.alignment = .center
        darkHeader.distribution = .equalSpacing

        let appearanceCaption = UILabel()
        appearanceCaption.text = "开启「跟随系统外观」后，随系统自动切换浅色 / 夜间模式；关闭后可手动指定夜间模式。"
        appearanceCaption.font = .systemFont(ofSize: 12)
        appearanceCaption.textColor = Theme.secondaryText
        appearanceCaption.numberOfLines = 0

        let appearanceSection = UIStackView(arrangedSubviews: [followHeader, darkHeader, appearanceCaption])
        appearanceSection.axis = .vertical
        appearanceSection.spacing = 10

        let stack = UIStackView(arrangedSubviews: [
            appearanceSection,
            fontSizeHeader, fontSizeSlider,
            lineSpacingHeader, lineSpacingSlider,
            prefetchSection,
            previewSection,
            filterSection,
            cellularSection,
            cacheSection,
            versionLabel
        ])
        stack.axis = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(24, after: appearanceSection)
        stack.setCustomSpacing(24, after: fontSizeSlider)
        stack.setCustomSpacing(24, after: lineSpacingSlider)
        stack.setCustomSpacing(24, after: prefetchSection)
        stack.setCustomSpacing(24, after: previewSection)
        stack.setCustomSpacing(24, after: filterSection)
        stack.setCustomSpacing(24, after: cellularSection)
        stack.setCustomSpacing(28, after: cacheSection)
        contentView.addSubview(stack)

        previewCard.translatesAutoresizingMaskIntoConstraints = false
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            previewCard.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            previewCard.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            previewCard.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            previewLabel.topAnchor.constraint(equalTo: previewCard.topAnchor, constant: 16),
            previewLabel.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 16),
            previewLabel.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -16),
            previewLabel.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: -16),

            stack.topAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: 28),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -30)
        ])
    }

    private func makeSectionTitle(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.textColor = Theme.titleText
        return label
    }

    private func makeHeaderRow(title: UILabel, value: UILabel) -> UIView {
        let row = UIStackView(arrangedSubviews: [title, value])
        row.axis = .horizontal
        row.alignment = .center
        return row
    }

    private func loadCurrentValues() {
        fontSizeSlider.value = Float(ReadingSettings.shared.fontSize)
        lineSpacingSlider.value = Float(ReadingSettings.shared.lineSpacing)
        updateValueLabels()
        refreshAppearanceControls()
        refreshListFilterControls()
    }

    private func refreshListFilterControls() {
        hideStickySwitch.isOn = ThreadListSettings.shared.hidesStickyThreads
        hideAdSwitch.isOn = ThreadListSettings.shared.hidesAdThreads
    }

    private func refreshAppearanceControls() {
        let manager = AppearanceManager.shared
        followSystemSwitch.isOn = manager.followsSystem
        if manager.followsSystem {
            darkModeSwitch.isOn = traitCollection.userInterfaceStyle == .dark
        } else {
            darkModeSwitch.isOn = manager.isDarkMode
        }
        darkModeSwitch.isEnabled = !manager.followsSystem
        darkModeSwitch.alpha = manager.followsSystem ? 0.5 : 1.0
    }

    private func updateValueLabels() {
        fontSizeValueLabel.text = "\(Int(ReadingSettings.shared.fontSize)) pt"
        lineSpacingValueLabel.text = "\(Int(ReadingSettings.shared.lineSpacing)) pt"
    }

    private func updatePreview() {
        var style = ContentFormatter.Style()
        style.font = .systemFont(ofSize: ReadingSettings.shared.fontSize)
        style.lineSpacing = ReadingSettings.shared.lineSpacing
        // 预览用自定义样式，务必关掉缓存，避免污染默认样式的缓存
        previewLabel.attributedText = ContentFormatter.format(previewText, style: style, useCache: false)
    }

    @objc private func fontSizeChanged() {
        // 取整，避免出现 15.37pt 这种值
        let rounded = CGFloat(fontSizeSlider.value.rounded())
        ReadingSettings.shared.fontSize = rounded
        fontSizeSlider.value = Float(rounded)
        updateValueLabels()
        updatePreview()
        ReadingSettings.shared.notifyChange()
    }

    @objc private func lineSpacingChanged() {
        let rounded = CGFloat(lineSpacingSlider.value.rounded())
        ReadingSettings.shared.lineSpacing = rounded
        lineSpacingSlider.value = Float(rounded)
        updateValueLabels()
        updatePreview()
        ReadingSettings.shared.notifyChange()
    }

    @objc private func prefetchSwitchChanged() {
        PrefetchManager.shared.isEnabled = prefetchSwitch.isOn
    }

    @objc private func previewSwitchChanged() {
        PrefetchManager.shared.showPreviewImages = previewSwitch.isOn
    }

    @objc private func cellularPrefetchSwitchChanged() {
        PrefetchManager.shared.allowsCellularPrefetch = cellularPrefetchSwitch.isOn
    }

    @objc private func hideStickySwitchChanged() {
        ThreadListSettings.shared.hidesStickyThreads = hideStickySwitch.isOn
    }

    @objc private func hideAdSwitchChanged() {
        ThreadListSettings.shared.hidesAdThreads = hideAdSwitch.isOn
    }

    // MARK: - 清理缓存

    private func refreshCacheSize() {
        cacheSizeLabel.text = "计算中…"
        let appBytes = UInt64(max(0, CacheManager.shared.totalCacheSizeBytes()))
        let urlBytes = UInt64(max(0, NetworkManager.shared.currentURLCacheDiskUsage))
        ImageLoader.getCacheSizeBytes { [weak self] imageBytes in
            let total = appBytes + urlBytes + imageBytes
            DispatchQueue.main.async {
                self?.cacheSizeLabel.text = SettingsViewController.formatBytes(total)
            }
        }
    }

    private static func formatBytes(_ bytes: UInt64) -> String {
        if bytes >= 1024 * 1024 {
            return String(format: "%.1f MB", Double(bytes) / 1024.0 / 1024.0)
        } else if bytes >= 1024 {
            return String(format: "%.0f KB", Double(bytes) / 1024.0)
        }
        return "\(bytes) B"
    }

    @objc private func clearCacheTapped() {
        let alert = UIAlertController(
            title: "清理缓存",
            message: "将清除已缓存的帖子内容、图片和网页缓存，不影响登录状态、收藏和历史记录。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "清理", style: .destructive) { [weak self] _ in
            self?.performClearCache()
        })
        present(alert, animated: true)
    }

    private func performClearCache() {
        PrefetchManager.shared.resetForCacheClear()
        CacheManager.shared.clearAllCache()
        ImageLoader.clearCache()
        NetworkManager.shared.clearURLCache()
        cacheSizeLabel.text = "已清理"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshCacheSize()
        }
    }

    @objc private func followSystemChanged() {
        let manager = AppearanceManager.shared
        if followSystemSwitch.isOn {
            manager.followsSystem = true
            refreshAppearanceControls()
        } else {
            let effectiveDark = darkModeSwitch.isOn
            manager.isDarkMode = effectiveDark
            manager.followsSystem = false
            refreshAppearanceControls()
        }
    }

    @objc private func darkModeChanged() {
        guard !AppearanceManager.shared.followsSystem else { return }
        AppearanceManager.shared.isDarkMode = darkModeSwitch.isOn
    }

    @objc private func resetTapped() {
        ReadingSettings.shared.reset()
        loadCurrentValues()
        updatePreview()
        ReadingSettings.shared.notifyChange()
        previewSwitch.isOn = true
        PrefetchManager.shared.showPreviewImages = true
        prefetchSwitch.isOn = true
        PrefetchManager.shared.isEnabled = true
        cellularPrefetchSwitch.isOn = false
        PrefetchManager.shared.allowsCellularPrefetch = false
        ThreadListSettings.shared.reset()
        refreshListFilterControls()
    }
}
