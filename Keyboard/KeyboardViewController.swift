import UIKit

final class KeyboardViewController: UIInputViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGray5

        let bigButton = UIButton(type: .system)
        bigButton.setTitle("测", for: .normal)
        bigButton.titleLabel?.font = .systemFont(ofSize: 44, weight: .medium)
        bigButton.backgroundColor = .systemBackground
        bigButton.layer.cornerRadius = 12
        bigButton.addTarget(self, action: #selector(insertTestCharacter), for: .touchUpInside)

        let globeButton = UIButton(type: .system)
        globeButton.setTitle("🌐", for: .normal)
        globeButton.titleLabel?.font = .systemFont(ofSize: 24)
        globeButton.addTarget(self, action: #selector(switchKeyboard), for: .touchUpInside)

        let deleteButton = UIButton(type: .system)
        deleteButton.setTitle("⌫", for: .normal)
        deleteButton.titleLabel?.font = .systemFont(ofSize: 24)
        deleteButton.addTarget(self, action: #selector(deleteBackward), for: .touchUpInside)

        let bottomRow = UIStackView(arrangedSubviews: [globeButton, deleteButton])
        bottomRow.axis = .horizontal
        bottomRow.distribution = .fillEqually
        bottomRow.spacing = 12

        let stack = UIStackView(arrangedSubviews: [bigButton, bottomRow])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            view.heightAnchor.constraint(equalToConstant: 220),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            bottomRow.heightAnchor.constraint(equalToConstant: 48)
        ])
    }

    @objc private func insertTestCharacter() {
        textDocumentProxy.insertText("测")
    }

    @objc private func switchKeyboard() {
        advanceToNextInputMode()
    }

    @objc private func deleteBackward() {
        textDocumentProxy.deleteBackward()
    }
}
