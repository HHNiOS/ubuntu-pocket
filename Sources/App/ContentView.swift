import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var vm = VMManager()
    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            ZStack {
                TerminalContainer(vm: vm)
                    .ignoresSafeArea(.keyboard, edges: .bottom)

                if vm.showBootOverlay {
                    bootOverlay
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: vm.showBootOverlay)
        .background(Color(red: 0.06, green: 0.07, blue: 0.10))
        .sheet(isPresented: $showSettings) {
            SettingsView(vm: vm)
        }
    }

    private var bootOverlay: some View {
        let t = vm.l10n
        let pct = Int((vm.bootProgress * 100).rounded())
        return ZStack {
            Color.black.opacity(0.78)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                HStack {
                    Text(vm.selectedArch.displayName)
                        .font(.headline)
                        .foregroundColor(.white)
                    Spacer()
                    Text("\(pct)%")
                        .font(.title2.monospacedDigit().bold())
                        .foregroundColor(.cyan)
                }

                ProgressView(value: vm.bootProgress, total: 1.0)
                    .progressViewStyle(.linear)
                    .tint(.cyan)

                HStack {
                    Text(vm.bootStageText)
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.9))
                    Spacer()
                }

                if !vm.bootLogTail.isEmpty {
                    Text(vm.bootLogTail)
                        .font(.caption2.monospaced())
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Color.white.opacity(0.06))
                        .cornerRadius(8)
                }

                if vm.shouldUseTCI {
                    Text(t.bootWaitHint)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button(t.showTerminalBtn) {
                    vm.dismissBootOverlay()
                }
                .font(.caption.bold())
                .foregroundColor(.cyan)
                .padding(.top, 4)
            }
            .padding(20)
            .frame(maxWidth: 340)
            .background(Color(red: 0.12, green: 0.13, blue: 0.19))
            .cornerRadius(16)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            )
            .padding(.horizontal, 24)
        }
    }

    private var headerBar: some View {
        let t = vm.l10n
        return HStack(spacing: 8) {
            Text(vm.selectedArch.shortLabel)
                .font(.caption.bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.10))
                .foregroundColor(.white)
                .clipShape(Capsule())

            Text(vm.jitEnabled ? "JIT" : (vm.shouldUseTCI ? "TCI" : "NO-JIT"))
                .font(.caption2.bold())
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(vm.jitEnabled ? Color.green.opacity(0.25) : Color.blue.opacity(0.25))
                .foregroundColor(vm.jitEnabled ? .green : .cyan)
                .clipShape(Capsule())

            Text(vm.statusMessage)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)

            Spacer()

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.body)
                    .foregroundColor(.secondary)
                    .padding(6)
            }

            Button {
                if vm.isRunning {
                    vm.sendRawCommand("poweroff")
                } else {
                    vm.startVM()
                }
            } label: {
                Text(vm.isPreparingImages ? "..." : (vm.isRunning ? t.poweroff : t.boot))
                    .font(.caption.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(vm.isRunning ? Color.red.opacity(0.8) : Color.blue)
                    .foregroundColor(.white)
                    .clipShape(Capsule())
            }
            .disabled(vm.isPreparingImages)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(red: 0.10, green: 0.11, blue: 0.16))
    }
}

private struct SettingsView: View {
    @ObservedObject var vm: VMManager
    @Environment(\.dismiss) private var dismiss
    @State private var showImporter = false

    var body: some View {
        let t = vm.l10n
        return NavigationStack {
            Form {
                Section(t.archSection) {
                    Picker(t.guestCPU, selection: $vm.selectedArch) {
                        ForEach(GuestArch.allCases) { arch in
                            Text(arch.displayName).tag(arch)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(vm.isRunning || vm.isPreparingImages)
                }

                Section {
                    Picker(t.enginePicker, selection: $vm.engineMode) {
                        Text(t.engineAuto).tag(TCGEngineMode.auto)
                        Text(t.engineTCI).tag(TCGEngineMode.tci)
                        Text(t.engineJIT).tag(TCGEngineMode.jit)
                    }
                    .pickerStyle(.segmented)
                    .disabled(vm.isRunning || vm.isPreparingImages)

                    Text(vm.engineMode == .jit && !vm.jitEnabled ? t.engineWarnNoJit : t.engineHintAuto)
                        .font(.caption)
                        .foregroundColor(vm.engineMode == .jit && !vm.jitEnabled ? .orange : .secondary)
                } header: {
                    Text(t.engineSection)
                }

                Section(t.resourcesSection) {
                    Stepper("RAM: \(vm.memoryMB) MB", value: $vm.memoryMB, in: 512...2048, step: 256)
                        .disabled(vm.isRunning)
                    Stepper("\(t.cpuCores): \(vm.cpuCores)", value: $vm.cpuCores, in: 1...4, step: 1)
                        .disabled(vm.isRunning)
                    Toggle(t.keepAwake, isOn: Binding(
                        get: { vm.keepAwake },
                        set: { vm.toggleKeepAwake($0) }
                    ))
                }

                Section(t.languageSection) {
                    Picker(t.languagePicker, selection: $vm.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.optionTitle(in: vm.language)).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section(t.imagesSection) {
                    HStack {
                        Text(t.statusLabel)
                        Spacer()
                        Text(vm.statusMessage)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.trailing)
                    }

                    Button(t.importCustom) {
                        showImporter = true
                    }
                    .disabled(vm.isRunning || vm.isPreparingImages)

                    if vm.hasBundledImages(for: vm.selectedArch) {
                        Button(t.resetBundled(vm.selectedArch.shortLabel), role: .destructive) {
                            vm.resetBundledImages()
                        }
                        .disabled(vm.isRunning || vm.isPreparingImages)
                    }
                }

                Section(t.pathsSection) {
                    Text(t.pathsNote)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle(t.settingsTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(t.done) { dismiss() }
                }
            }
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
    }
}
