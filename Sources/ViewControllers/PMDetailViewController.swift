import UIKit
import SDWebImage

class PMDetailViewController: UIViewController {

    private let uid: Int
    private let username: String

    private let tableView = UITableView()
    private let replyBar = UIView()
    private let emojiButton = UIButton(type: .system)
    private let replyTextView = UITextView()
    private lazy var emojiPicker: EmojiPickerView = {
        let picker = EmojiPickerView(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 264))
        picker.onSelect = { [weak self] code in
            guard let self = self else { return }
            self.replyTextView.insertText(code)
            self.textViewDidChange(self.replyTextView)
        }
        picker.onKeyboard = { [weak self] in
            self?.switchToSystemKeyboard()
        }
        return picker
    }()
    private var isEmojiInputMode = false
    private var sendBarButton: UIBarButtonItem?
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private var replyBarBottom: NSLayoutConstraint?
    private var keyboardOverlap: CGFloat = 0

    private var messages: [PMMessage] = []
    private var formhash: String = ""

    init(uid: Int, username: String) {
        self.uid = uid
        self.username = username
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        setupKeyboardHandling()
        loadPMDetail()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupUI() {
        title = "与 \(username) 的对话"
        view.backgroundColor = Theme.background

        setupReplyBar()
        setupTableView()
        setupLoadingIndicator()
    }

    private func setupReplyBar() {
        replyBar.backgroundColor = Theme.card
        Theme.applyBorder(replyBar)
        replyBar.layer.borderWidth = 0.5
        view.addSubview(replyBar)

        replyTextView.backgroundColor = Theme.background
        replyTextView.textColor = Theme.foreground
        replyTextView.font = .systemFont(ofSize: 15)
        replyTextView.layer.cornerRadius = 8
        Theme.applyBorder(replyTextView)
        replyTextView.layer.borderWidth = 0.5
        replyTextView.textContainerInset = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        replyTextView.isScrollEnabled = false
        replyTextView.delegate = self
        replyBar.addSubview(replyTextView)

        emojiButton.setImage(UIImage(systemName: "face.smiling", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)), for: .normal)
        emojiButton.tintColor = Theme.secondaryText
        emojiButton.accessibilityLabel = "表情"
        emojiButton.addTarget(self, action: #selector(emojiButtonTapped), for: .touchUpInside)
        replyBar.addSubview(emojiButton)

        replyBar.translatesAutoresizingMaskIntoConstraints = false
        replyTextView.translatesAutoresizingMaskIntoConstraints = false
        emojiButton.translatesAutoresizingMaskIntoConstraints = false

        let bottom = replyBar.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -view.safeAreaInsets.bottom)
        replyBarBottom = bottom

        NSLayoutConstraint.activate([
            replyBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            replyBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottom,
            replyBar.heightAnchor.constraint(greaterThanOrEqualToConstant: 56),

            emojiButton.leadingAnchor.constraint(equalTo: replyBar.leadingAnchor, constant: 8),
            emojiButton.centerYAnchor.constraint(equalTo: replyBar.centerYAnchor),
            emojiButton.widthAnchor.constraint(equalToConstant: 36),
            emojiButton.heightAnchor.constraint(equalToConstant: 36),

            replyTextView.leadingAnchor.constraint(equalTo: emojiButton.trailingAnchor, constant: 4),
            replyTextView.topAnchor.constraint(equalTo: replyBar.topAnchor, constant: 8),
            replyTextView.bottomAnchor.constraint(equalTo: replyBar.bottomAnchor, constant: -8),
            replyTextView.trailingAnchor.constraint(equalTo: replyBar.trailingAnchor, constant: -12),
            replyTextView.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
            replyTextView.heightAnchor.constraint(lessThanOrEqualToConstant: 100)
        ])

        setupSendButton()
    }

    // MARK: - Emoji Input

    @objc private func emojiButtonTapped() {
        if isEmojiInputMode {
            switchToSystemKeyboard()
        } else {
            showEmojiPicker()
        }
    }

    private func showEmojiPicker() {
        isEmojiInputMode = true
        replyTextView.inputView = emojiPicker
        replyTextView.reloadInputViews()
        if !replyTextView.isFirstResponder {
            replyTextView.becomeFirstResponder()
        }
        updateEmojiButtonAppearance()
    }

    private func switchToSystemKeyboard() {
        isEmojiInputMode = false
        replyTextView.inputView = nil
        replyTextView.reloadInputViews()
        if !replyTextView.isFirstResponder {
            replyTextView.becomeFirstResponder()
        }
        updateEmojiButtonAppearance()
    }

    private func updateEmojiButtonAppearance() {
        emojiButton.tintColor = isEmojiInputMode ? Theme.primary : Theme.secondaryText
        emojiButton.backgroundColor = isEmojiInputMode ? Theme.primary.withAlphaComponent(0.12) : .clear
        emojiButton.layer.cornerRadius = 8
    }

    /// 发送按钮放右上角导航栏：键盘弹出时始终可见，不会被输入法遮住。
    private func setupSendButton() {
        let item = UIBarButtonItem(title: "发送", style: .done, target: self, action: #selector(sendTapped))
        item.tintColor = Theme.primary
        item.setTitleTextAttributes([
            .font: UIFont.systemFont(ofSize: 17, weight: .semibold),
            .foregroundColor: Theme.primary
        ], for: .normal)
        item.setTitleTextAttributes([
            .font: UIFont.systemFont(ofSize: 17, weight: .semibold),
            .foregroundColor: Theme.secondaryText
        ], for: .disabled)
        navigationItem.rightBarButtonItem = item
        sendBarButton = item
    }

    // MARK: - Keyboard

    /// 键盘弹出时把底部输入栏整体抬到键盘上方（table 底边跟着 replyBar 走），收起时落回安全区底部。
    private func setupKeyboardHandling() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(keyboardWillChangeFrame(_:)),
                           name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardWillHide(_:)),
                           name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        if keyboardOverlap == 0 {
            replyBarBottom?.constant = -view.safeAreaInsets.bottom
        }
    }

    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard let info = notification.userInfo,
              let endFrame = (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        let duration = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let curve = (info[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7

        let frameInView = view.convert(endFrame, from: nil)
        let overlap = max(0, view.bounds.maxY - frameInView.minY)
        keyboardOverlap = overlap
        replyBarBottom?.constant = overlap > 0 ? -overlap : -view.safeAreaInsets.bottom
        UIView.animate(withDuration: duration, delay: 0, options: UIView.AnimationOptions(rawValue: curve << 16), animations: {
            self.view.layoutIfNeeded()
        }, completion: { _ in
            if overlap > 0 { self.scrollToBottom() }
        })
    }

    @objc private func keyboardWillHide(_ notification: Notification) {
        keyboardOverlap = 0
        let info = notification.userInfo
        let duration = (info?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let curve = (info?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7
        replyBarBottom?.constant = -view.safeAreaInsets.bottom
        UIView.animate(withDuration: duration, delay: 0, options: UIView.AnimationOptions(rawValue: curve << 16), animations: {
            self.view.layoutIfNeeded()
        })
    }

    private func setupTableView() {
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(PMMessageCell.self, forCellReuseIdentifier: PMMessageCell.identifier)
        tableView.keyboardDismissMode = .interactive
        view.addSubview(tableView)

        tableView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: replyBar.topAnchor)
        ])
    }

    private func setupLoadingIndicator() {
        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.color = Theme.primary
        view.addSubview(loadingIndicator)

        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    private func loadPMDetail() {
        loadingIndicator.startAnimating()

        // 改走原生请求。WebView 会被 Cloudflare 拦（页面根本加载不出来，
        // 之前 didFailLoadForFrame -999 就是这个原因），且 outerHTML 再重解码会乱码。
        print("[PMDetail] Loading PM natively...")

        Task { [weak self] in
            guard let self = self else { return }
            do {
                let detail = try await NetworkManager.shared.fetchPMDetail(uid: self.uid)
                await MainActor.run {
                    self.loadingIndicator.stopAnimating()
                    print("[PMDetail] Loaded \(detail.messages.count) messages")
                    self.messages = detail.messages
                    self.formhash = detail.formhash ?? ""
                    self.tableView.reloadData()
                    self.scrollToBottom()
                }
            } catch {
                await MainActor.run {
                    self.loadingIndicator.stopAnimating()
                    print("[PMDetail] Failed to load: \(error.localizedDescription)")
                }
            }
        }
    }

    private func scrollToBottom() {
        guard !messages.isEmpty else { return }
        let indexPath = IndexPath(row: messages.count - 1, section: 0)
        tableView.scrollToRow(at: indexPath, at: .bottom, animated: false)
    }

    @objc private func sendTapped() {
        guard let message = replyTextView.text, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        guard !formhash.isEmpty else {
            showAlert(title: "提示", message: "正在加载表单数据，请稍后再试")
            return
        }

        setSending(true)

        // 原生发送。WebView 页面根本加载不出来（被 Cloudflare 拦），
        // 之前靠 JS form.submit() 发私信在真机上不可用。
        Task { [weak self] in
            guard let self = self else { return }
            do {
                _ = try await NetworkManager.shared.sendPM(uid: self.uid, message: message, formhash: self.formhash)
                await MainActor.run {
                    self.replyTextView.text = ""
                    self.setSending(false)
                    self.loadPMDetail()
                }
            } catch {
                await MainActor.run {
                    self.setSending(false)
                    self.showAlert(title: "错误", message: "发送失败: \(error.localizedDescription)")
                }
            }
        }
    }

    private func setSending(_ sending: Bool) {
        sendBarButton?.isEnabled = !sending
        sendBarButton?.title = sending ? "发送中…" : "发送"
    }

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "确定", style: .default))
        present(alert, animated: true)
    }
}

// MARK: - UITableViewDataSource & UITableViewDelegate

extension PMDetailViewController: UITableViewDataSource, UITableViewDelegate {

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return messages.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: PMMessageCell.identifier, for: indexPath) as? PMMessageCell else {
            return UITableViewCell()
        }
        let message = messages[indexPath.row]
        cell.configure(with: message)
        return cell
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        return UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
        return 80
    }
}

// MARK: - UITextViewDelegate

extension PMDetailViewController: UITextViewDelegate {

    func textViewDidChange(_ textView: UITextView) {
        let size = textView.sizeThatFits(CGSize(width: textView.bounds.width, height: .greatestFiniteMagnitude))
        if size.height != textView.bounds.height {
            textView.isScrollEnabled = size.height > 100
        }
    }
}

// MARK: - PM Message Cell

class PMMessageCell: UITableViewCell {

    static let identifier = "PMMessageCell"

    private let bubbleView = UIView()
    private let avatarImageView = UIImageView()
    private let authorLabel = UILabel()
    private let dateLabel = UILabel()
    private let contentLabel = UILabel()

    private var isSelfMessage = false

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        backgroundColor = .clear
        selectionStyle = .none

        bubbleView.layer.cornerRadius = 12
        contentView.addSubview(bubbleView)

        avatarImageView.backgroundColor = Theme.muted
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.layer.cornerRadius = 18
        avatarImageView.clipsToBounds = true
        avatarImageView.tintColor = Theme.secondaryText
        bubbleView.addSubview(avatarImageView)

        authorLabel.font = .systemFont(ofSize: 11)
        authorLabel.textColor = Theme.secondaryText
        bubbleView.addSubview(authorLabel)

        dateLabel.font = .systemFont(ofSize: 11)
        dateLabel.textColor = Theme.secondaryText
        dateLabel.textAlignment = .right
        bubbleView.addSubview(dateLabel)

        contentLabel.font = .systemFont(ofSize: 14)
        contentLabel.numberOfLines = 0
        contentLabel.lineBreakMode = .byWordWrapping
        bubbleView.addSubview(contentLabel)

        bubbleView.translatesAutoresizingMaskIntoConstraints = false
        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        authorLabel.translatesAutoresizingMaskIntoConstraints = false
        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        contentLabel.translatesAutoresizingMaskIntoConstraints = false
    }

    func configure(with message: PMMessage) {
        self.isSelfMessage = message.isSelf

        authorLabel.text = message.author
        dateLabel.text = message.postDate
        if let blocks = message.blocks, !blocks.isEmpty {
            var style = BlockContentRenderer.Style()
            style.font = .systemFont(ofSize: 14)
            style.lineSpacing = 3
            style.textColor = Theme.foreground
            style.secondaryTextColor = Theme.secondaryText
            style.linkColor = Theme.primary
            style.codeFont = .monospacedSystemFont(ofSize: 13, weight: .regular)
            style.codeBackground = Theme.muted
            contentLabel.attributedText = BlockContentRenderer.render(blocks, style: style)
        } else {
            contentLabel.attributedText = nil
            contentLabel.text = message.content
        }

        if let avatarURL = message.authorAvatar, !avatarURL.isEmpty {
            if avatarURL.hasPrefix("http") {
                avatarImageView.sd_setImage(with: URL(string: avatarURL), placeholderImage: UIImage(systemName: "person.circle.fill"))
            } else {
                avatarImageView.image = UIImage(systemName: "person.circle.fill")
            }
        } else {
            avatarImageView.image = UIImage(systemName: "person.circle.fill")
        }

        updateConstraints(isSelf: message.isSelf)
        updateBubbleAppearance(isSelf: message.isSelf)
    }

    private func updateConstraints(isSelf: Bool) {
        NSLayoutConstraint.deactivate(bubbleView.constraints)

        if isSelf {
            NSLayoutConstraint.activate([
                bubbleView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
                bubbleView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
                bubbleView.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 60),
                bubbleView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
                bubbleView.widthAnchor.constraint(lessThanOrEqualToConstant: 280),

                avatarImageView.trailingAnchor.constraint(equalTo: bubbleView.trailingAnchor, constant: -8),
                avatarImageView.topAnchor.constraint(equalTo: bubbleView.topAnchor, constant: 8),
                avatarImageView.widthAnchor.constraint(equalToConstant: 36),
                avatarImageView.heightAnchor.constraint(equalToConstant: 36),

                dateLabel.trailingAnchor.constraint(equalTo: avatarImageView.leadingAnchor, constant: -8),
                dateLabel.topAnchor.constraint(equalTo: bubbleView.topAnchor, constant: 8),

                authorLabel.trailingAnchor.constraint(equalTo: dateLabel.leadingAnchor, constant: -4),
                authorLabel.centerYAnchor.constraint(equalTo: dateLabel.centerYAnchor),

                contentLabel.topAnchor.constraint(equalTo: avatarImageView.bottomAnchor, constant: 4),
                contentLabel.leadingAnchor.constraint(equalTo: bubbleView.leadingAnchor, constant: 12),
                contentLabel.trailingAnchor.constraint(equalTo: bubbleView.trailingAnchor, constant: -12),
                contentLabel.bottomAnchor.constraint(equalTo: bubbleView.bottomAnchor, constant: -8)
            ])
        } else {
            NSLayoutConstraint.activate([
                bubbleView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
                bubbleView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
                bubbleView.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -60),
                bubbleView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
                bubbleView.widthAnchor.constraint(lessThanOrEqualToConstant: 280),

                avatarImageView.leadingAnchor.constraint(equalTo: bubbleView.leadingAnchor, constant: 8),
                avatarImageView.topAnchor.constraint(equalTo: bubbleView.topAnchor, constant: 8),
                avatarImageView.widthAnchor.constraint(equalToConstant: 36),
                avatarImageView.heightAnchor.constraint(equalToConstant: 36),

                authorLabel.leadingAnchor.constraint(equalTo: avatarImageView.trailingAnchor, constant: 8),
                authorLabel.topAnchor.constraint(equalTo: bubbleView.topAnchor, constant: 8),

                dateLabel.leadingAnchor.constraint(equalTo: authorLabel.trailingAnchor, constant: 4),
                dateLabel.centerYAnchor.constraint(equalTo: authorLabel.centerYAnchor),

                contentLabel.topAnchor.constraint(equalTo: avatarImageView.bottomAnchor, constant: 4),
                contentLabel.leadingAnchor.constraint(equalTo: bubbleView.leadingAnchor, constant: 12),
                contentLabel.trailingAnchor.constraint(equalTo: bubbleView.trailingAnchor, constant: -12),
                contentLabel.bottomAnchor.constraint(equalTo: bubbleView.bottomAnchor, constant: -8)
            ])
        }
    }

    private func updateBubbleAppearance(isSelf: Bool) {
        if isSelf {
            bubbleView.backgroundColor = Theme.primary.withAlphaComponent(0.2)
            contentLabel.textColor = Theme.foreground
        } else {
            bubbleView.backgroundColor = Theme.card
            contentLabel.textColor = Theme.foreground
        }
    }
}
