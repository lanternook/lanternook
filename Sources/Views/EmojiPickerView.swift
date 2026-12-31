import UIKit

/// 私信输入框使用的表情面板（作为 UITextView.inputView）。
/// 分「默认 / 酷猴 / 呆呆」三组，点选后把论坛原生表情代码插入正文，由 Discuz 转成图片。
final class EmojiPickerView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {

    var onSelect: ((String) -> Void)?
    var onKeyboard: (() -> Void)?

    private let topBar = UIStackView()
    private let separator = UIView()
    private var categoryButtons: [UIButton] = []
    private let keyboardButton = UIButton(type: .system)
    private let collectionView: UICollectionView
    private var selectedGroup = 0

    override init(frame: CGRect) {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 6
        layout.minimumLineSpacing = 6
        layout.sectionInset = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth]
        backgroundColor = Theme.card
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        return CGSize(width: UIView.noIntrinsicMetric, height: 264)
    }

    private func setupUI() {
        topBar.axis = .horizontal
        topBar.alignment = .center
        topBar.spacing = 6
        topBar.distribution = .fill
        addSubview(topBar)

        for (index, title) in EmojiManager.groupTitles.enumerated() {
            let button = UIButton(type: .system)
            button.tag = index
            button.setTitle(title, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
            button.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
            button.addTarget(self, action: #selector(categoryTapped(_:)), for: .touchUpInside)
            categoryButtons.append(button)
            topBar.addArrangedSubview(button)
        }

        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        topBar.addArrangedSubview(spacer)

        keyboardButton.setTitle("键盘", for: .normal)
        keyboardButton.setImage(UIImage(systemName: "keyboard"), for: .normal)
        keyboardButton.tintColor = Theme.secondaryText
        keyboardButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        keyboardButton.setTitleColor(Theme.secondaryText, for: .normal)
        keyboardButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        keyboardButton.addTarget(self, action: #selector(keyboardTapped), for: .touchUpInside)
        topBar.addArrangedSubview(keyboardButton)

        separator.backgroundColor = Theme.separatorLine
        addSubview(separator)

        collectionView.backgroundColor = Theme.card
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(EmojiGridCell.self, forCellWithReuseIdentifier: "EmojiGridCell")
        collectionView.showsVerticalScrollIndicator = true
        collectionView.alwaysBounceVertical = true
        addSubview(collectionView)

        updateCategoryAppearance()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width > 0 ? bounds.width : UIScreen.main.bounds.width
        let barHeight: CGFloat = 44
        topBar.frame = CGRect(x: 10, y: 0, width: width - 20, height: barHeight)
        separator.frame = CGRect(x: 0, y: barHeight - 0.5, width: width, height: 0.5)
        collectionView.frame = CGRect(x: 0, y: barHeight, width: width, height: max(0, bounds.height - barHeight))
        if let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout {
            let available = width - 20
            let itemWidth = floor(available / 6)
            layout.itemSize = CGSize(width: itemWidth, height: itemWidth)
        }
    }

    private func updateCategoryAppearance() {
        for (index, button) in categoryButtons.enumerated() {
            let selected = index == selectedGroup
            button.setTitleColor(selected ? Theme.primary : Theme.secondaryText, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 14, weight: selected ? .semibold : .medium)
            button.backgroundColor = selected ? Theme.primary.withAlphaComponent(0.12) : .clear
            button.layer.cornerRadius = 6
        }
    }

    @objc private func categoryTapped(_ sender: UIButton) {
        guard sender.tag >= 0, sender.tag < EmojiManager.groups.count else { return }
        selectedGroup = sender.tag
        updateCategoryAppearance()
        collectionView.reloadData()
        collectionView.setContentOffset(.zero, animated: false)
    }

    @objc private func keyboardTapped() {
        onKeyboard?()
    }

    // MARK: - UICollectionView

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return EmojiManager.groups[selectedGroup].count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "EmojiGridCell", for: indexPath) as! EmojiGridCell
        let info = EmojiManager.groups[selectedGroup][indexPath.item]
        let dark = traitCollection.userInterfaceStyle == .dark
        cell.configure(info: info, dark: dark)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let info = EmojiManager.groups[selectedGroup][indexPath.item]
        UISelectionFeedbackGenerator().selectionChanged()
        onSelect?(info.code)
    }
}

private final class EmojiGridCell: UICollectionViewCell {

    private let imageView = UIImageView()
    private let codeLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = Theme.secondary
        contentView.layer.cornerRadius = 8
        contentView.clipsToBounds = true

        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(imageView)

        codeLabel.font = .systemFont(ofSize: 10)
        codeLabel.textColor = Theme.secondaryText
        codeLabel.textAlignment = .center
        codeLabel.numberOfLines = 1
        codeLabel.adjustsFontSizeToFitWidth = true
        codeLabel.minimumScaleFactor = 0.6
        codeLabel.isHidden = true
        codeLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(codeLabel)

        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            imageView.widthAnchor.constraint(equalTo: contentView.widthAnchor, multiplier: 0.72),
            imageView.heightAnchor.constraint(equalTo: contentView.heightAnchor, multiplier: 0.72),
            codeLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            codeLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
            codeLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageView.image = nil
        codeLabel.isHidden = true
    }

    func configure(info: ForumEmojiInfo, dark: Bool) {
        if let image = EmojiManager.image(for: info, dark: dark) {
            imageView.image = image
            imageView.isHidden = false
            codeLabel.isHidden = true
        } else {
            imageView.isHidden = true
            codeLabel.text = info.code
            codeLabel.isHidden = false
        }
    }
}
