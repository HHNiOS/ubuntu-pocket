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
        return vc
    }

    func updateUIViewController(_ uiViewController: TerminalHostController, context: Context) {}
}

final class TerminalHostController: UIViewController, TerminalViewDelegate {
    private var terminalView: TerminalView!
    var onSend: ((ArraySlice<UInt8>) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0)

        terminalView = TerminalView(frame: view.bounds)
        terminalView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        terminalView.terminalDelegate = self
        terminalView.nativeForegroundColor = UIColor(red: 0.88, green: 0.90, blue: 0.96, alpha: 1.0)
        terminalView.nativeBackgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0)
        terminalView.font = UIFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        terminalView.inputAccessoryView = buildAccessoryBar()

        view.addSubview(terminalView)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        _ = terminalView.becomeFirstResponder()
    }

    func feed(_ bytes: [UInt8]) {
        terminalView.feed(byteArray: bytes[...])
    }

    private func buildAccessoryBar() -> UIView {
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: 38))
        bar.barStyle = .black
        bar.isTranslucent = true

        let keys: [(String, [UInt8])] = [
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
            ("~", [0x7e])
        ]

        var items: [UIBarButtonItem] = []
        for (idx, item) in keys.enumerated() {
            let btn = UIBarButtonItem(title: item.0, style: .plain, target: self, action: #selector(keyTapped(_:)))
            btn.tag = idx
            items.append(btn)
        }
        items.append(UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil))
        items.append(UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(dismissKeyboard)))
        bar.items = items
        bar.accessibilityElements = keys.map { $0.1 }
        return bar
    }

    @objc private func keyTapped(_ sender: UIBarButtonItem) {
        let sequences: [[UInt8]] = [
            [0x1b], [0x09], [0x03], [0x04], [0x1a],
            [0x1b, 0x5b, 0x41], [0x1b, 0x5b, 0x42],
            [0x1b, 0x5b, 0x44], [0x1b, 0x5b, 0x43],
            [0x7c], [0x7e]
        ]
        guard sender.tag >= 0, sender.tag < sequences.count else { return }
        onSend?(sequences[sender.tag][...])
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
