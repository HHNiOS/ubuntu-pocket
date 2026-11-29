import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var vm = VMManager()
    @State private var showImporter = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            TerminalContainer(vm: vm)
                .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .background(Color(red: 0.06, green: 0.07, blue: 0.10))
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.data, .item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                urls.forEach { vm.importFile(from: $0) }
            }
        }
    }

    private var headerBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Picker("Arch", selection: $vm.selectedArch) {
                    ForEach(GuestArch.allCases) { arch in
                        Text(arch.rawValue.uppercased()).tag(arch)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 165)
                .disabled(vm.isRunning)
                .onChange(of: vm.selectedArch) { _ in vm.refreshStatus() }

                Text(vm.jitEnabled ? "JIT" : "NO-JIT")
                    .font(.caption2.bold())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(vm.jitEnabled ? Color.green.opacity(0.25) : Color.orange.opacity(0.25))
                    .foregroundColor(vm.jitEnabled ? .green : .orange)
                    .clipShape(Capsule())

                Spacer()

                Button {
                    showImporter = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .disabled(vm.isRunning)

                Toggle("", isOn: Binding(
                    get: { vm.keepAwake },
                    set: { vm.toggleKeepAwake($0) }
                ))
                .labelsHidden()
                .scaleEffect(0.8)

                Button {
                    if vm.isRunning {
                        vm.sendRawCommand("poweroff")
                    } else {
                        vm.startVM()
                    }
                } label: {
                    Text(vm.isRunning ? "Poweroff" : "Boot")
                        .font(.caption.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(vm.isRunning ? Color.red.opacity(0.8) : Color.blue)
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }
            }

            HStack {
                Text(vm.statusMessage)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer()
                Stepper("RAM \(vm.memoryMB)M", value: $vm.memoryMB, in: 512...2048, step: 256)
                    .font(.caption2)
                    .fixedSize()
                    .disabled(vm.isRunning)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(red: 0.10, green: 0.11, blue: 0.16))
    }
}
