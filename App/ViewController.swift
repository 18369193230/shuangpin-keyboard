import UIKit

final class ViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let label = UILabel()
        label.numberOfLines = 0
        label.font = .systemFont(ofSize: 17)
        label.text = """
        侧载验证包

        1. 设置 → 通用 → 键盘 → 键盘 → 添加新键盘，选「双拼验证」
        2. 回到这里，点下面输入框
        3. 长按地球键切换到「双拼验证」
        4. 点大按键，能上屏「测」字即验证通过
        """

        let field = UITextField()
        field.borderStyle = .roundedRect
        field.placeholder = "点这里测试上屏"
        field.font = .systemFont(ofSize: 20)

        let stack = UIStackView(arrangedSubviews: [label, field])
        stack.axis = .vertical
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 40),
            field.heightAnchor.constraint(equalToConstant: 52)
        ])
    }
}
