import SwiftTerm
import SwiftUI
import UIKit

struct TerminalContainer: UIViewControllerRepresentable {
    @ObservedObject var vm: VMManager

    func makeUIViewController(context: Context) -> TerminalHostController {
        let vc = TerminalHostController()
        vc.onSend = { data in
            vm.sendSerial(data)
        }
        vm.onSerialOutput = { [weak vc] bytes in
            vc?.feed(bytes)
        }
        vc.applyStyle(theme: vm.terminalTheme, fontStyle: vm.terminalFont, fontSize: CGFloat(vm.terminalFontSize))
        return vc
    }

    func updateUIViewController(_ uiViewController: TerminalHostController, context: Context) {
        uiViewController.applyStyle(
            theme: vm.terminalTheme,
            fontStyle: vm.terminalFont,
            fontSize: CGFloat(vm.terminalFontSize)
        )
    }
}

final class TerminalHostController: UIViewController, TerminalViewDelegate {
    private var terminalView: TerminalView!
    private var currentTheme: TerminalTheme?
    private var currentFont: TerminalFontStyle?
    private var currentFontSize: CGFloat = 0
    var onSend: ((ArraySlice<UInt8>) -> Void)?

    private let accessoryKeys: [(label: String, bytes: [UInt8])] = [
        ("Esc", [0x1b]),
        ("Tab", [0x09]),
        ("Ctrl+C", [0x03]),
        ("Ctrl+D", [0x04]),
        ("Ctrl+Z", [0x1a]),
        ("↑", [0x1b, 0x5b, 0x41]),
        ("↓", [0x1b, 0x5b, 0x42]),
        ("←", [0x1b, 0x5b, 0x44]),
        ("→", [0x1b, 0x5b, 0x43]),
        ("|", [0x7c]),
        ("~", [0x7e]),
        ("/", [0x2f]),
        ("-", [0x2d])
    ]

    override func viewDidLoad() {
        super.viewDidLoad()
        let theme = currentTheme ?? .ubuntuAubergine
        let fontStyle = currentFont ?? .sfMono
        let fontSize = currentFontSize > 0 ? currentFontSize : 13

        view.backgroundColor = theme.backgroundColor

        terminalView = TerminalView(frame: view.bounds)
        terminalView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        terminalView.terminalDelegate = self
        terminalView.nativeForegroundColor = theme.foregroundColor
        terminalView.nativeBackgroundColor = theme.backgroundColor
        terminalView.font = fontStyle.uiFont(size: fontSize)
        terminalView.inputAccessoryView = buildAccessoryBar()

        view.addSubview(terminalView)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        _ = terminalView.becomeFirstResponder()
    }

    func applyStyle(theme: TerminalTheme, fontStyle: TerminalFontStyle, fontSize: CGFloat) {
        let themeChanged = currentTheme != theme
        let fontChanged = currentFont != fontStyle || currentFontSize != fontSize
        currentTheme = theme
        currentFont = fontStyle
        currentFontSize = fontSize

        guard isViewLoaded, terminalView != nil else { return }
        if themeChanged {
            view.backgroundColor = theme.backgroundColor
            terminalView.nativeForegroundColor = theme.foregroundColor
            terminalView.nativeBackgroundColor = theme.backgroundColor
        }
        if fontChanged {
            terminalView.font = fontStyle.uiFont(size: fontSize)
        }
    }

    func feed(_ bytes: [UInt8]) {
        terminalView.feed(byteArray: bytes[...])
    }

    private func buildAccessoryBar() -> UIView {
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: 44))
        bar.barStyle = .black
        bar.isTranslucent = false
        bar.barTintColor = UbuntuPalette.uiYaruBar
        bar.tintColor = UbuntuPalette.uiTextPrimary

        var items: [UIBarButtonItem] = []
        for (idx, item) in accessoryKeys.enumerated() {
            let btn = UIBarButtonItem(title: item.label, style: .plain, target: self, action: #selector(keyTapped(_:)))
            btn.tag = idx
            btn.setTitleTextAttributes([
                .font: UIFont.monospacedSystemFont(ofSize: 13, weight: .medium),
                .foregroundColor: UbuntuPalette.uiTextPrimary
            ], for: .normal)
            items.append(btn)
        }
        items.append(UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil))
        let doneBtn = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(dismissKeyboard))
        doneBtn.tintColor = UbuntuPalette.uiOrange
        items.append(doneBtn)
        bar.items = items
        return bar
    }

    @objc private func keyTapped(_ sender: UIBarButtonItem) {
        guard sender.tag >= 0, sender.tag < accessoryKeys.count else { return }
        onSend?(accessoryKeys[sender.tag].bytes[...])
    }

    @objc private func dismissKeyboard() {
        terminalView.resignFirstResponder()
    }

    // MARK: - TerminalViewDelegate
    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        onSend?(data)
    }

    func scrolled(source: TerminalView, position: Double) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func clipboardCopy(source: TerminalView, content: Data) {
        UIPasteboard.general.string = String(data: content, encoding: .utf8)
    }
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
