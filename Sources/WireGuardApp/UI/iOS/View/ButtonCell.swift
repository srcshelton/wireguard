// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import UIKit

class ButtonCell: UITableViewCell {
    var buttonText: String {
        get { return button.title(for: .normal) ?? "" }
        set(value) { button.setTitle(value, for: .normal) }
    }
    var hasDestructiveAction: Bool {
        get { return button.tintColor == .systemRed }
        set(value) { button.tintColor = value ? .systemRed : buttonStandardTintColor }
    }
    var onTapped: (() -> Void)?

    let button: UIButton = {
        let button = UIButton(type: .system)
        button.titleLabel?.font = UIFont.preferredFont(forTextStyle: .body)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        return button
    }()

    var buttonStandardTintColor: UIColor

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        buttonStandardTintColor = button.tintColor
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        contentView.addSubview(button)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            contentView.layoutMarginsGuide.bottomAnchor.constraint(equalTo: button.bottomAnchor),
            button.centerXAnchor.constraint(equalTo: contentView.centerXAnchor)
        ])

        button.addTarget(self, action: #selector(buttonTapped), for: .touchUpInside)
    }

    @objc func buttonTapped() {
        onTapped?()
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        button.menu = nil
        button.showsMenuAsPrimaryAction = false
        buttonText = ""
        button.isEnabled = true
        button.accessibilityIdentifier = nil
        onTapped = nil
        hasDestructiveAction = false
    }
}

/// A grouped table heading with an adjacent, independently accessible action.
final class ListSectionActionHeader: UITableViewHeaderFooterView {
    private let label = UILabel()
    private let button = UIButton(type: .system)

    var isActionHidden = false {
        didSet {
            button.isHidden = isActionHidden
            accessibilityElements = isActionHidden ? [label] : [label, button]
        }
    }

    init(title: String, symbol: String, actionLabel: String, identifier: String, destructive: Bool = false,
         action: @escaping (UIButton) -> Void) {
        super.init(reuseIdentifier: nil)
        label.text = title
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.accessibilityTraits.insert(.header)

        button.setImage(UIImage(systemName: symbol), for: .normal)
        if destructive { button.tintColor = .systemRed }
        button.accessibilityLabel = actionLabel
        button.accessibilityIdentifier = identifier
        button.addAction(UIAction { [weak button] _ in
            if let button { action(button) }
        }, for: .touchUpInside)

        isAccessibilityElement = false
        accessibilityElements = [label, button]

        let stack = UIStackView(arrangedSubviews: [label, button])
        stack.alignment = .center
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let margins = contentView.layoutMarginsGuide
        let buttonWidth = button.widthAnchor.constraint(equalToConstant: 44)
        buttonWidth.priority = .defaultHigh // UIStackView collapses hidden actions to zero width.
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: margins.trailingAnchor),
            stack.topAnchor.constraint(equalTo: margins.topAnchor),
            stack.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
            stack.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            buttonWidth,
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
