import UIKit

final class FilterChipsView: UIView {
    var onSelect: ((CaptureFilter) -> Void)?

    private let scrollView = UIScrollView()
    private let stackView = UIStackView()
    private var buttons: [CaptureFilter: UIButton] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        stackView.axis = .horizontal
        stackView.spacing = 8
        stackView.alignment = .center
        stackView.translatesAutoresizingMaskIntoConstraints = false

        scrollView.addSubview(stackView)
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.heightAnchor.constraint(equalToConstant: 34),

            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 2),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -2),
            stackView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
        ])

        for filter in CaptureFilter.allCases {
            let button = UIButton(type: .system)
            button.layer.cornerRadius = 15
            button.layer.cornerCurve = .continuous
            button.clipsToBounds = true
            button.addAction(UIAction { [weak self] _ in
                Haptics.selection()
                self?.onSelect?(filter)
            }, for: .touchUpInside)
            stackView.addArrangedSubview(button)
            buttons[filter] = button
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(selected: CaptureFilter, counts: [CaptureFilter: Int]) {
        for filter in CaptureFilter.allCases {
            guard let button = buttons[filter] else { continue }
            let isSelected = (filter == selected)
            let count = counts[filter] ?? 0

            let title = NSMutableAttributedString(
                string: filter.displayTitle,
                attributes: [
                    .font: UIFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: isSelected ? UIColor.white : UIColor.label,
                ]
            )
            if count > 0 || filter == .all {
                title.append(NSAttributedString(
                    string: " \(count)",
                    attributes: [
                        .font: UIFont.monospacedSystemFont(ofSize: 10.5, weight: .medium),
                        .foregroundColor: isSelected ? UIColor.white.withAlphaComponent(0.85) : UIColor.secondaryLabel,
                    ]
                ))
            }

            var config = UIButton.Configuration.plain()
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 11, bottom: 6, trailing: 11)
            config.attributedTitle = AttributedString(title)
            button.configuration = config
            button.backgroundColor = isSelected ? tintColor : .secondarySystemGroupedBackground
        }
    }
}


final class FilterChipsCell: UITableViewCell {
    static let reuseIdentifier = "FilterChipsCell"

    var onSelect: ((CaptureFilter) -> Void)? {
        get { chipsView.onSelect }
        set { chipsView.onSelect = newValue }
    }

    private let chipsView = FilterChipsView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        chipsView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(chipsView)
        NSLayoutConstraint.activate([
            chipsView.topAnchor.constraint(equalTo: contentView.topAnchor),
            chipsView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            chipsView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            chipsView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(selected: CaptureFilter, counts: [CaptureFilter: Int]) {
        chipsView.configure(selected: selected, counts: counts)
    }
}
