import UIKit

@MainActor
final class SettingsViewController: UIViewController {
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var doneItem: UIBarButtonItem?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        let done = UIBarButtonItem(
            title: L10n.t(.done),
            style: .done,
            target: self,
            action: #selector(dismissSelf)
        )
        doneItem = done
        navigationItem.leftBarButtonItem = done

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "SettingsCell")
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        applyLanguage()
    }

    private func applyLanguage() {
        title = L10n.t(.settings)
        doneItem?.title = L10n.t(.done)
        tableView.reloadData()
    }

    @objc private func dismissSelf() {
        dismiss(animated: true)
    }

    private var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? version : "\(version) (\(build))"
    }
}

extension SettingsViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int {
        2
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? AppLanguage.allCases.count : 2
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? L10n.t(.language) : L10n.t(.about)
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 0 ? L10n.t(.languageFooter) : nil
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "SettingsCell", for: indexPath)
        var config = cell.defaultContentConfiguration()
        if indexPath.section == 0 {
            let language = AppLanguage.allCases[indexPath.row]
            config.text = language.displayName
            cell.accessoryType = language == LanguageManager.shared.preference ? .checkmark : .none
            cell.selectionStyle = .default
        } else if indexPath.row == 0 {
            // Version info uses the unified link style and opens the
            // project repository.
            config.text = L10n.t(.version)
            config.secondaryText = versionText
            config.textProperties.color = .systemBlue
            config.secondaryTextProperties.color = .systemBlue
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
        } else {
            config.text = L10n.t(.projectHome)
            config.secondaryText = L10n.t(.openProjectHome)
            config.textProperties.color = .systemBlue
            config.secondaryTextProperties.color = .systemBlue
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
        }
        cell.contentConfiguration = config
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 1 {
            if let url = URL(string: "https://github.com/lzy0699/MitmCat") {
                UIApplication.shared.open(url)
            }
            return
        }
        guard indexPath.section == 0 else { return }
        Haptics.selection()
        LanguageManager.shared.setPreference(AppLanguage.allCases[indexPath.row])
        // Refresh this screen immediately; other screens observe the
        // language-change notification.
        applyLanguage()
    }
}
