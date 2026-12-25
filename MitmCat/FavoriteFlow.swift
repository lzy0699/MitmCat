import UIKit

/// Shared "add to favorites" flow used by every entry point (main list,
/// session list, group list, detail screen): already-favorited requests are
/// removed directly; new favorites first ask which group to save into,
/// with an option to create a new group on the spot.
@MainActor
enum FavoriteFlow {
    static func toggleFavorite(
        _ capture: Capture,
        store: CaptureStore,
        from viewController: UIViewController,
        toast: ToastPresenter,
        sourceView: UIView? = nil,
        barButtonItem: UIBarButtonItem? = nil
    ) {
        if store.isFavorite(capture) {
            store.removeFavorite(capture)
            toast.show(L10n.t(.removedFromFavorites))
            return
        }
        presentGroupPicker(
            for: capture,
            store: store,
            from: viewController,
            toast: toast,
            sourceView: sourceView,
            barButtonItem: barButtonItem
        )
    }

    private static func presentGroupPicker(
        for capture: Capture,
        store: CaptureStore,
        from viewController: UIViewController,
        toast: ToastPresenter,
        sourceView: UIView?,
        barButtonItem: UIBarButtonItem?
    ) {
        let sheet = UIAlertController(
            title: L10n.t(.addToFavorites),
            message: L10n.t(.chooseGroup),
            preferredStyle: .actionSheet
        )
        for group in store.favoriteGroups {
            let count = store.favorites(inGroup: group.id).count
            let title = count > 0 ? "\(group.displayName) (\(count))" : group.displayName
            sheet.addAction(UIAlertAction(title: title, style: .default) { _ in
                store.addFavorite(capture, to: group.id)
                toast.show(L10n.f(.addedToGroup, group.displayName))
            })
        }
        sheet.addAction(UIAlertAction(title: L10n.t(.newGroup), style: .default) { _ in
            presentCreateGroup(
                for: capture,
                store: store,
                from: viewController,
                toast: toast
            )
        })
        sheet.addAction(UIAlertAction(title: L10n.t(.cancel), style: .cancel))

        if let popover = sheet.popoverPresentationController {
            if let barButtonItem {
                popover.barButtonItem = barButtonItem
            } else if let sourceView {
                popover.sourceView = sourceView
                popover.sourceRect = sourceView.bounds
            } else {
                popover.sourceView = viewController.view
                popover.sourceRect = CGRect(
                    x: viewController.view.bounds.midX,
                    y: viewController.view.bounds.midY,
                    width: 1,
                    height: 1
                )
            }
        }
        viewController.present(sheet, animated: true)
    }

    /// Creates a group (merging into an existing group with the same name)
    /// and saves the capture into it.
    private static func presentCreateGroup(
        for capture: Capture,
        store: CaptureStore,
        from viewController: UIViewController,
        toast: ToastPresenter
    ) {
        let alert = UIAlertController(
            title: L10n.t(.createGroup),
            message: nil,
            preferredStyle: .alert
        )
        alert.addTextField { textField in
            textField.placeholder = L10n.t(.groupNamePlaceholder)
            textField.autocapitalizationType = .none
            textField.returnKeyType = .done
        }
        alert.addAction(UIAlertAction(title: L10n.t(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.t(.create), style: .default) { _ in
            let name = alert.textFields?.first?.text?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty else { return }
            let group = store.createFavoriteGroup(named: name)
            store.addFavorite(capture, to: group.id)
            toast.show(L10n.f(.addedToGroup, group.displayName))
        })
        viewController.present(alert, animated: true)
    }

    /// Rename prompt with a text field. Empty names are not saved; when
    /// `onSave` returns false (e.g. duplicate group name) an explanatory
    /// alert is shown and nothing changes.
    static func presentRename(
        title: String,
        currentName: String,
        from viewController: UIViewController,
        onSave: @escaping (String) -> Bool
    ) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addTextField { textField in
            textField.text = currentName
            textField.placeholder = L10n.t(.namePlaceholder)
            textField.autocapitalizationType = .none
            textField.returnKeyType = .done
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: L10n.t(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.t(.save), style: .default) { _ in
            let name = alert.textFields?.first?.text?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty else { return }
            if !onSave(name) {
                let exists = UIAlertController(
                    title: L10n.t(.groupExistsMessage),
                    message: nil,
                    preferredStyle: .alert
                )
                exists.addAction(UIAlertAction(title: L10n.t(.done), style: .default))
                viewController.present(exists, animated: true)
            }
        })
        viewController.present(alert, animated: true)
    }
}
