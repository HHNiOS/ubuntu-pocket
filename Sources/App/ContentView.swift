import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var vm = VMManager()
    @State private var showSettings = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
                .overlay(Color.white.opacity(0.08))
            ZStack {
                TerminalContainer(vm: vm)
                    .ignoresSafeArea(.keyboard, edges: .bottom)

                if vm.showBootOverlay {
                    bootOverlay
                        .transition(reduceMotion ? .identity : .opacity)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: vm.showBootOverlay)
        .background(Color(vm.terminalTheme.backgroundColor))
        .sheet(isPresented: $showSettings) {
            SettingsView(vm: vm)
        }
    }

    private var headerBar: some View {
        let t = vm.l10n
        let modeLabel = vm.jitEnabled ? "JIT" : (vm.shouldUseTCI ? "TCI" : "NO-JIT")
        let modeColor: Color = vm.jitEnabled
            ? UbuntuPalette.success
            : (vm.shouldUseTCI ? UbuntuPalette.info : UbuntuPalette.warning)

        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(UbuntuPalette.orange)
                    .frame(width: 28, height: 28)
                Image(systemName: "terminal.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(vm.selectedArch.shortLabel)
                        .font(.caption.weight(.bold))
                        .foregroundColor(UbuntuPalette.textPrimary)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(modeColor)
                            .frame(width: 6, height: 6)
                        Text(modeLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(UbuntuPalette.textPrimary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Capsule())
                }

                Text(vm.statusMessage)
                    .font(.caption2)
                    .foregroundColor(UbuntuPalette.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                showSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(UbuntuPalette.textPrimary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(t.settingsA11y)

            Button {
                if vm.isRunning {
                    vm.sendRawCommand("poweroff")
                } else {
                    vm.startVM()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: vm.isRunning ? "power" : "play.fill")
                        .font(.caption2.weight(.bold))
                        .accessibilityHidden(true)
                    Text(vm.isPreparingImages ? "..." : (vm.isRunning ? t.poweroff : t.boot))
                        .font(.caption.weight(.bold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(vm.isRunning ? UbuntuPalette.danger : Color(red: 0xC8 / 255.0, green: 0x3E / 255.0, blue: 0x11 / 255.0))
                .foregroundColor(.white)
                .clipShape(Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .disabled(vm.isPreparingImages)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(UbuntuPalette.yaruBar)
    }

    private var bootOverlay: some View {
        let t = vm.l10n
        let pct = Int((vm.bootProgress * 100).rounded())
        return ZStack {
            UbuntuPalette.aubergineDeep.opacity(0.86)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(UbuntuPalette.orange)
                            .frame(width: 36, height: 36)
                        Image(systemName: "terminal.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(vm.selectedArch.displayName)
                            .font(.headline)
                            .foregroundColor(UbuntuPalette.textPrimary)
                        Text(vm.shouldUseTCI ? "TCI (No-JIT)" : "TCG JIT")
                            .font(.caption)
                            .foregroundColor(UbuntuPalette.textSecondary)
                    }

                    Spacer()

                    Text("\(pct)%")
                        .font(.title2.monospacedDigit().bold())
                        .foregroundColor(UbuntuPalette.orange)
                }

                ProgressView(value: vm.bootProgress, total: 1.0)
                    .progressViewStyle(.linear)
                    .tint(UbuntuPalette.orange)

                HStack {
                    Text(vm.bootStageText)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(UbuntuPalette.textPrimary)
                    Spacer()
                }

                if !vm.bootLogTail.isEmpty {
                    Text(vm.bootLogTail)
                        .font(vm.terminalFont.swiftUIFont(size: 11))
                        .foregroundColor(UbuntuPalette.textSecondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(UbuntuPalette.aubergine.opacity(0.7))
                        .cornerRadius(8)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.white.opacity(0.08), lineWidth: 1)
                        )
                }

                if vm.shouldUseTCI {
                    Text(t.bootWaitHint)
                        .font(.caption)
                        .foregroundColor(UbuntuPalette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button {
                    vm.dismissBootOverlay()
                } label: {
                    Text(t.showTerminalBtn)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(UbuntuPalette.orange)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.white.opacity(0.06))
                        .cornerRadius(10)
                }
            }
            .padding(20)
            .frame(maxWidth: 360)
            .background(UbuntuPalette.yaruCard)
            .cornerRadius(16)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(UbuntuPalette.orange.opacity(0.35), lineWidth: 1)
            )
            .padding(.horizontal, 24)
        }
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
                Section {
                    terminalPreview
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        .listRowBackground(Color.clear)
                } header: {
                    Text(t.previewTitle)
                }

                Section {
                    Picker(t.terminalTheme, selection: $vm.terminalTheme) {
                        ForEach(TerminalTheme.allCases) { theme in
                            Text(theme.title(in: vm.language)).tag(theme)
                        }
                    }

                    Picker(t.terminalFont, selection: $vm.terminalFont) {
                        ForEach(TerminalFontStyle.allCases) { font in
                            Text(font.displayName).tag(font)
                        }
                    }

                    Stepper(t.terminalFontSize(vm.terminalFontSize), value: $vm.terminalFontSize, in: 10...20, step: 1)
                } header: {
                    Label(t.terminalSection, systemImage: "textformat")
                }

                Section {
                    Picker(t.guestCPU, selection: $vm.selectedArch) {
                        ForEach(GuestArch.allCases) { arch in
                            Text(arch.displayName).tag(arch)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(vm.isRunning || vm.isPreparingImages)
                } header: {
                    Label(t.archSection, systemImage: "cpu")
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
                        .foregroundColor(vm.engineMode == .jit && !vm.jitEnabled ? UbuntuPalette.warning : UbuntuPalette.textSecondary)
                } header: {
                    Label(t.engineSection, systemImage: "bolt.fill")
                }

                Section {
                    Stepper("RAM: \(vm.memoryMB) MB", value: $vm.memoryMB, in: 512...2048, step: 256)
                        .disabled(vm.isRunning)
                    Stepper("\(t.cpuCores): \(vm.cpuCores)", value: $vm.cpuCores, in: 1...4, step: 1)
                        .disabled(vm.isRunning)
                    Toggle(t.keepAwake, isOn: Binding(
                        get: { vm.keepAwake },
                        set: { vm.toggleKeepAwake($0) }
                    ))
                } header: {
                    Label(t.resourcesSection, systemImage: "memorychip")
                }

                Section {
                    Picker(t.languagePicker, selection: $vm.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.optionTitle(in: vm.language)).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Label(t.languageSection, systemImage: "globe")
                }

                Section {
                    HStack {
                        Text(t.statusLabel)
                        Spacer()
                        Text(vm.statusMessage)
                            .foregroundColor(UbuntuPalette.textSecondary)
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
                } header: {
                    Label(t.imagesSection, systemImage: "internaldrive")
                }

                Section {
                    Text(t.pathsNote)
                        .font(.caption)
                        .foregroundColor(UbuntuPalette.textSecondary)
                } header: {
                    Label(t.pathsSection, systemImage: "folder")
                }
            }
            .scrollContentBackground(.hidden)
            .background(UbuntuPalette.yaruSurface)
            .tint(UbuntuPalette.orange)
            .navigationTitle(t.settingsTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(t.done) { dismiss() }
                        .foregroundColor(UbuntuPalette.orange)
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
        .preferredColorScheme(.dark)
    }

    private var terminalPreview: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(UbuntuPalette.orange).frame(width: 8, height: 8)
                Circle().fill(Color.white.opacity(0.25)).frame(width: 8, height: 8)
                Circle().fill(Color.white.opacity(0.25)).frame(width: 8, height: 8)
                Spacer()
                Text("ubuntu@pocket: ~")
                    .font(.caption2)
                    .foregroundColor(UbuntuPalette.textSecondary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(UbuntuPalette.yaruBar)

            VStack(alignment: .leading, spacing: 4) {
                Text("ubuntu@pocket:~$ uname -a")
                Text("Linux ubuntu-pocket 6.8.0 \(vm.selectedArch.rawValue)")
                    .opacity(0.85)
                Text("ubuntu@pocket:~$ _")
                    .foregroundColor(UbuntuPalette.orange)
            }
            .font(vm.terminalFont.swiftUIFont(size: CGFloat(vm.terminalFontSize)))
            .foregroundColor(Color(vm.terminalTheme.foregroundColor))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(vm.terminalTheme.backgroundColor))
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
    }
}
