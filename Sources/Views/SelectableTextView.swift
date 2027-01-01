import UIKit

/// 正文可选中复制文本视图：不滚动、不可编辑、支持系统长按选择与链接菜单。
final class SelectableTextView: UITextView {

    init() {
        super.init(frame: .zero, textContainer: nil)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isEditable = false
        isSelectable = true
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        textContainer.widthTracksTextView = true
        dataDetectorTypes = []
        adjustsFontForContentSizeCategory = false
        linkTextAttributes = [
            .foregroundColor: Theme.linkText,
            .underlineStyle: 0
        ]
        setContentCompressionResistancePriority(.required, for: .vertical)
        setContentHuggingPriority(.required, for: .vertical)
    }
}
