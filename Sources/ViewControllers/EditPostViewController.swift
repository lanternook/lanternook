import UIKit

protocol EditPostViewControllerDelegate: AnyObject {
    func editPostViewControllerDidSave(_ controller: EditPostViewController)
    func editPostViewControllerDidCancel(_ controller: EditPostViewController)
}

/// 编辑帖子楼层（对照 NG EditPost）：
/// GET post.php?action=edit 取原文（subject/message/formhash/posttime），保存时 POST post.php?action=edit&editsubmit=yes。
class EditPostViewController: UIViewController {

    weak var delegate: EditPostViewControllerDelegate?

    private let tid: Int
    private let pid: Int
    private let fid: Int
    private let page: Int
    private let floorNumber: Int

    private let scrollView = UIScrollView()
    private let contentView = UIView()
    private let stackView = UIStackView()
    private let subjectLabel = UILabel()
    private let subjectField = UITextField()
    private let messageLabel = UILabel()
    private let messageTextView = UITextView()
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private var saveButton: UIBarButtonItem?
    private var keyboardAvoidance: KeyboardAvoidance?

    private var formInfo: NetworkManager.EditPostFormInfo?
    private var isSaving = false

    init(tid: Int, pid: Int, fid: Int, page: Int = 1, floorNumber: Int = 0) {
        self.tid = tid
        self.pid = pid
        self.fid = fid
        self.page = max(1, page)
        self.floorNumber = floorNumber
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        keyboardAvoidance = KeyboardAvoidance(hostView: view, scrollView: scrollView)
        loadForm()
    }

    private func setupUI() {
        title = floorNumber > 0 ? "编辑 #\(floorNumber)楼" : "编辑帖子"
        view.backgroundColor = Theme.background

        let cancelItem = UIBarButtonItem(title: "取消", style: .plain, target: self, action: #selector(cancelTapped))
        cancelItem.tintColor = Theme.primary
        navigationItem.leftBarButtonItem = cancelItem

        let saveItem = UIBarButtonItem(title: "保存", style: .done, target: self, action: #selector(saveTapped))
        saveItem.tintColor = Theme.primary
        saveItem.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 17, weight: .semibold)], for: .normal)
        saveItem.isEnabled = false
        navigationItem.rightBarButtonItem = saveItem
        saveButton = saveItem

        view.addSubview(scrollView)
        scrollView.addSubview(contentView)
        contentView.addSubview(stackView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.translatesAutoresizingMaskIntoConstraints = false
        stackView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentView.topAnchor.constraint(equalTo: scrollView.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            contentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor),

            stackView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            stackView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            stackView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            stackView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -24)
        ])

        stackView.axis = .vertical
        stackView.spacing = 8
        stackView.alignment = .fill

        subjectLabel.text = "标题"
        subjectLabel.font = .systemFont(ofSize: 14, weight: .medium)
        subjectLabel.textColor = Theme.secondaryText

        subjectField.font = .systemFont(ofSize: 16)
        subjectField.textColor = Theme.foreground
        subjectField.backgroundColor = Theme.muted
        subjectField.layer.cornerRadius = 8
        subjectField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        subjectField.leftViewMode = .always
        subjectField.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        subjectField.rightViewMode = .always
        subjectField.heightAnchor.constraint(equalToConstant: 42).isActive = true

        messageLabel.text = "正文（支持 BBCode，原有 [attachimg] 标签请保留）"
        messageLabel.font = .systemFont(ofSize: 14, weight: .medium)
        messageLabel.textColor = Theme.secondaryText
        messageLabel.numberOfLines = 0

        messageTextView.font = .systemFont(ofSize: 16)
        messageTextView.backgroundColor = Theme.muted
        messageTextView.textColor = Theme.foreground
        messageTextView.layer.borderWidth = 1
        Theme.applyBorder(messageTextView)
        messageTextView.layer.cornerRadius = 8
        messageTextView.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        messageTextView.heightAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true

        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.color = Theme.primary
        let loadingRow = UIStackView(arrangedSubviews: [loadingIndicator])
        loadingRow.axis = .horizontal
        loadingRow.alignment = .center
        loadingRow.spacing = 8

        stackView.addArrangedSubview(subjectLabel)
        stackView.addArrangedSubview(subjectField)
        stackView.addArrangedSubview(messageLabel)
        stackView.addArrangedSubview(messageTextView)
        stackView.addArrangedSubview(loadingRow)
        subjectLabel.isHidden = true
        subjectField.isHidden = true
    }

    private func loadForm() {
        loadingIndicator.startAnimating()
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let info = try await NetworkManager.shared.fetchEditForm(tid: self.tid, pid: self.pid, fid: self.fid, page: self.page)
                await MainActor.run {
                    self.loadingIndicator.stopAnimating()
                    self.formInfo = info
                    self.messageTextView.text = info.message
                    let hasSubject = !info.subject.isEmpty
                    self.subjectLabel.isHidden = !hasSubject
                    self.subjectField.isHidden = !hasSubject
                    self.subjectField.text = info.subject
                    self.saveButton?.isEnabled = true
                }
            } catch {
                await MainActor.run {
                    self.loadingIndicator.stopAnimating()
                    self.showAlert(title: "加载失败", message: error.localizedDescription, onDismiss: { [weak self] in
                        self?.dismiss(animated: true)
                    })
                }
            }
        }
    }

    @objc private func cancelTapped() {
        delegate?.editPostViewControllerDidCancel(self)
        dismiss(animated: true)
    }

    @objc private func saveTapped() {
        guard !isSaving else { return }
        view.endEditing(true)
        guard let info = formInfo else {
            showAlert(title: "提示", message: "正在加载表单数据，请稍后再试")
            return
        }
        let message = messageTextView.text ?? ""
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showAlert(title: "错误", message: "正文不能为空")
            return
        }
        let subject: String? = subjectField.isHidden ? nil : (subjectField.text ?? "")
        setSaving(true)
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let ok = try await NetworkManager.shared.editPost(
                    tid: self.tid,
                    pid: self.pid,
                    fid: info.fid,
                    page: self.page,
                    subject: subject,
                    message: message,
                    formhash: info.formhash,
                    posttime: info.posttime
                )
                await MainActor.run {
                    self.setSaving(false)
                    if ok {
                        self.delegate?.editPostViewControllerDidSave(self)
                        self.dismiss(animated: true)
                    } else {
                        self.showAlert(title: "失败", message: "编辑保存失败")
                    }
                }
            } catch {
                await MainActor.run {
                    self.setSaving(false)
                    self.showAlert(title: "错误", message: error.localizedDescription)
                }
            }
        }
    }

    private func setSaving(_ saving: Bool) {
        isSaving = saving
        saveButton?.title = saving ? "保存中…" : "保存"
        saveButton?.isEnabled = !saving
    }

    private func showAlert(title: String, message: String, onDismiss: (() -> Void)? = nil) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in onDismiss?() })
        present(alert, animated: true)
    }
}
