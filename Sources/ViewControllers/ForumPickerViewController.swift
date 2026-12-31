import UIKit

/// 侧栏版块管理页：多选要放到左侧栏的常用版块（默认 Discovery + Buy & Sell），点侧栏版块即打开对应列表。
final class ForumPickerViewController: UIViewController {

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var forums: [Forum] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "侧栏版块"
        view.backgroundColor = Theme.background

        let doneItem = UIBarButtonItem(title: "完成", style: .done, target: self, action: #selector(doneTapped))
        doneItem.tintColor = Theme.primary
        navigationItem.rightBarButtonItem = doneItem

        tableView.backgroundColor = Theme.background
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "ForumPickerCell")
        view.addSubview(tableView)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        reloadForums()
        refreshCatalog()
    }

    private func reloadForums() {
        let selected = ForumSelectionManager.shared.selectedFids
        let all = ForumSelectionManager.shared.availableForums
        let selectedForums = selected.compactMap { fid in all.first(where: { $0.fid == fid }) }
        let others = all.filter { !selected.contains($0.fid) }
        forums = selectedForums + others
        tableView.reloadData()
    }

    private func refreshCatalog() {
        Task { [weak self] in
            if let fetched = try? await NetworkManager.shared.fetchForumListWithoutCache() {
                ForumSelectionManager.shared.updateCatalog(fetched)
                await MainActor.run {
                    self?.reloadForums()
                }
            }
        }
    }

    @objc private func doneTapped() {
        dismiss(animated: true)
    }
}

extension ForumPickerViewController: UITableViewDataSource, UITableViewDelegate {

    func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return forums.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return "勾选的版块会显示在左侧栏（至少保留一个）"
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        return "默认已选 Discovery 和 Buy & Sell。点按可多选其他版块作为侧栏快捷入口；点击侧栏版块会直接打开该版块。"
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "ForumPickerCell", for: indexPath)
        let forum = forums[indexPath.row]
        let selected = ForumSelectionManager.shared.isSelected(forum.fid)
        let shortName = ForumSelectionManager.shared.shortName(for: forum)
        cell.textLabel?.text = shortName
        cell.textLabel?.font = .systemFont(ofSize: 16, weight: selected ? .semibold : .regular)
        cell.textLabel?.textColor = selected ? Theme.primary : Theme.foreground
        cell.backgroundColor = Theme.card
        cell.accessoryType = selected ? .checkmark : .none
        cell.tintColor = Theme.primary
        if forum.name != shortName {
            cell.detailTextLabel?.text = forum.name
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let forum = forums[indexPath.row]
        if ForumSelectionManager.shared.isSelected(forum.fid) {
            let ok = ForumSelectionManager.shared.deselect(forum.fid)
            if !ok {
                let alert = UIAlertController(title: "至少保留一个版块", message: "首页需要展示至少一个版块的帖子", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "知道了", style: .default))
                present(alert, animated: true)
            }
        } else {
            ForumSelectionManager.shared.select(forum.fid)
        }
        reloadForums()
    }
}