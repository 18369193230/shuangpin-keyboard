import UIKit

final class ViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "自然双拼"

        let label = UILabel()
        label.numberOfLines = 0
        label.font = .systemFont(ofSize: 16)
        label.text = """
        只支持自然码双拼的自用输入法。

        启用：设置 → 通用 → 键盘 → 键盘 → 添加新键盘，选「自然双拼」。
        剪贴板历史需要开启「完全访问」，在同一页点「自然双拼」打开开关。

        功能：
        · 自然码双拼连打选词，空格上屏
        · 键位上滑输入数字和符号，长按逗号出标点栏
        · 删除键：长按连删，左滑逐字删，不松手右滑恢复
        · 剪贴板历史、复制选中、粘贴
        · 表情面板
        · 数字计算，算式和结果都能上屏
        · 双/英切换，英文直输
        · 震动反馈强度可调（键盘工具栏齿轮里），无键盘音效
        · 按住空格滑动移动光标（上下滑换行）
        · 拼音在输入框里以全拼展示，相邻键按错有纠错候选
        · 数字九宫格，符号页多分类（123 后点「符」）
        """

        let field = UITextField()
        field.borderStyle = .roundedRect
        field.placeholder = "点这里测试输入"
        field.font = .systemFont(ofSize: 20)

        let textView = UITextView()
        textView.font = .systemFont(ofSize: 17)
        textView.layer.borderColor = UIColor.systemGray4.cgColor
        textView.layer.borderWidth = 0.5
        textView.layer.cornerRadius = 8
        textView.text = "多行测试区。\n试试连打一整句，再按住删除键左滑删、右滑恢复。"

        let stack = UIStackView(arrangedSubviews: [label, field, textView])
        stack.axis = .vertical
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            field.heightAnchor.constraint(equalToConstant: 52),
            textView.heightAnchor.constraint(equalToConstant: 140)
        ])
    }
}
