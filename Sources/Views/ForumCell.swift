import UIKit

class ForumCell: UITableViewCell {

    static let identifier = "ForumCell"

    private let nameLabel = UILabel()
    private let descriptionLabel = UILabel()
    private let statsLabel = UILabel()
    private let iconView = UIImageView()
    private let sepLine = UIView()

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

        // Icon with gradient background
        iconView.backgroundColor = Theme.primary.withAlphaComponent(0.15)
        iconView.tintColor = Theme.primary
        iconView.contentMode = .center
        iconView.layer.cornerRadius = 9
        iconView.clipsToBounds = true

        nameLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        nameLabel.textColor = Theme.titleText
        nameLabel.numberOfLines = 1

        descriptionLabel.font = .systemFont(ofSize: 12)
        descriptionLabel.textColor = Theme.secondaryText
        descriptionLabel.numberOfLines = 2

        statsLabel.font = .systemFont(ofSize: 11)
        statsLabel.textColor = Theme.secondaryText

        sepLine.backgroundColor = Theme.separatorLine

        contentView.addSubview(iconView)
        contentView.addSubview(nameLabel)
        contentView.addSubview(descriptionLabel)
        contentView.addSubview(statsLabel)
        contentView.addSubview(sepLine)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        descriptionLabel.translatesAutoresizingMaskIntoConstraints = false
        statsLabel.translatesAutoresizingMaskIntoConstraints = false
        sepLine.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            iconView.widthAnchor.constraint(equalToConstant: 36),
            iconView.heightAnchor.constraint(equalToConstant: 36),

            nameLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 11),
            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),

            descriptionLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            descriptionLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            descriptionLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),

            statsLabel.topAnchor.constraint(equalTo: descriptionLabel.bottomAnchor, constant: 3),
            statsLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            statsLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -11),

            sepLine.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            sepLine.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: 0),
            sepLine.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: 0),
            sepLine.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale)
        ])
    }

    func configure(with forum: Forum) {
        nameLabel.text = forum.name
        descriptionLabel.text = forum.description.isEmpty ? "暂无描述" : forum.description
        statsLabel.text = "主题 \(forum.threadCount) · 帖子 \(forum.postCount)"

        // Set icon based on forum type
        iconView.image = UIImage(systemName: "bubble.left.and.bubble.right.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        UIView.animate(withDuration: 0.12) {
            self.contentView.alpha = highlighted ? 0.55 : 1.0
        }
    }
}
