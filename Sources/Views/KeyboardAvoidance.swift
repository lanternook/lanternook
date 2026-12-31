import UIKit

/// 给“整页滚动 + 编辑区”类页面统一做键盘避让：
/// - 键盘弹出/变化时把 scrollView.contentInset.bottom 设为键盘与页面底部的重叠高度（再加一点留白），
///   让内容可以滚到键盘上方，而不是被输入法盖住；
/// - 键盘动画结束后，把当前第一响应者（以及可选的“必须可见”视图）滚到键盘上方可见区域；
/// - 键盘收起时恢复 inset。
///
/// 页面只需持有它（强引用），生命周期随 VC 释放（deinit 自动移除通知监听）。
final class KeyboardAvoidance: NSObject {

    private weak var hostView: UIView?
    private weak var scrollView: UIScrollView?
    private weak var keepVisibleView: UIView?
    private let extraPadding: CGFloat
    private var overlap: CGFloat = 0

    init(hostView: UIView, scrollView: UIScrollView, keepVisibleView: UIView? = nil, extraPadding: CGFloat = 16) {
        self.hostView = hostView
        self.scrollView = scrollView
        self.keepVisibleView = keepVisibleView
        self.extraPadding = extraPadding
        super.init()

        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(keyboardWillChangeFrame(_:)),
                           name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardWillHide(_:)),
                           name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func applyInset(_ inset: CGFloat) {
        guard let scrollView = scrollView else { return }
        scrollView.contentInset.bottom = inset
        scrollView.verticalScrollIndicatorInsets.bottom = inset
    }

    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard let hostView = hostView, let info = notification.userInfo,
              let endFrame = (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        let duration = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let curve = (info[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7

        // 键盘与页面底部重叠的高度（scrollView 底边与页面底边对齐时即为其底部 inset）
        let frameInView = hostView.convert(endFrame, from: nil)
        let newOverlap = max(0, hostView.bounds.maxY - frameInView.minY)
        overlap = newOverlap
        let inset = newOverlap > 0 ? newOverlap + extraPadding : 0

        UIView.animate(withDuration: duration, delay: 0, options: UIView.AnimationOptions(rawValue: curve << 16), animations: {
            self.applyInset(inset)
            hostView.layoutIfNeeded()
        }, completion: { _ in
            self.scrollActiveViewIntoView()
        })
    }

    @objc private func keyboardWillHide(_ notification: Notification) {
        let info = notification.userInfo
        let duration = (info?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let curve = (info?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7
        overlap = 0
        UIView.animate(withDuration: duration, delay: 0, options: UIView.AnimationOptions(rawValue: curve << 16), animations: {
            self.applyInset(0)
        })
    }

    private func scrollActiveViewIntoView() {
        guard overlap > 0, let hostView = hostView, let scrollView = scrollView else { return }
        guard let active = Self.findFirstResponder(in: hostView) else { return }
        let visibleHeight = scrollView.bounds.height - scrollView.adjustedContentInset.bottom
        guard visibleHeight > 0 else { return }

        let activeRect = active.convert(active.bounds, to: scrollView).insetBy(dx: 0, dy: -12)
        if let keep = keepVisibleView, keep.window != nil, !keep.isHidden {
            let keepRect = keep.convert(keep.bounds, to: scrollView).insetBy(dx: 0, dy: -10)
            let combined = activeRect.union(keepRect)
            if combined.height <= visibleHeight {
                scrollView.scrollRectToVisible(combined, animated: true)
                return
            }
        }
        // 高度放不下时优先保证当前输入区域可见
        let target = CGRect(
            x: activeRect.minX,
            y: activeRect.minY,
            width: activeRect.width,
            height: min(visibleHeight, activeRect.height + 64)
        )
        scrollView.scrollRectToVisible(target, animated: true)
    }

    private static func findFirstResponder(in view: UIView) -> UIView? {
        if view.isFirstResponder { return view }
        for sub in view.subviews {
            if let found = findFirstResponder(in: sub) { return found }
        }
        return nil
    }
}
