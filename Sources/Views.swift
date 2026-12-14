import SwiftUI
import AppKit

enum InterfaceMetrics {
    static let cardCorner: CGFloat = 16
    static let innerCorner: CGFloat = 12
    static let cardPadding: CGFloat = 18
    static let pagePadding: CGFloat = 24
    static let sectionSpacing: CGFloat = 16
    static let controlSpacing: CGFloat = 10
    static let sidebarWidth: CGFloat = 216
}

struct AppBackdrop: View {
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

struct GlassCard<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: InterfaceMetrics.cardCorner, style: .continuous)
        content
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(InterfaceMetrics.cardPadding)
            .background(Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.55 : 0.14)))
    }
}

// Glass belongs to the navigation layer; content cards use standard materials.
private struct NavigationSurface: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder var body: some View {
        if reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
        } else {
#if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 0))
            } else {
                Rectangle().fill(.regularMaterial)
            }
#else
            Rectangle().fill(.regularMaterial)
#endif
        }
    }
}

struct Sidebar: View {
    @Binding var selection: SectionItem
    @ObservedObject var settings: AppSettings

    private let workflowItems: [SectionItem] = [.overview, .dfu, .library, .restore]
    private let utilityItems: [SectionItem] = [.downloads, .history]

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "laptopcomputer.and.arrow.down")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Target Mac DFU").font(.headline)
                    Text("DFU · IPSW · Restore").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 20)

            List(selection: Binding<SectionItem?>(
                get: { selection },
                set: { if let item = $0 { selection = item } }
            )) {
                Section {
                    ForEach(workflowItems) { row($0) }
                }
                Section {
                    ForEach(utilityItems) { row($0) }
                    row(.settings)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            if settings.demoMode {
                Label(L10n.text("Демо-режим", "Demo mode", settings.language), systemImage: "testtube.2")
                    .font(.callout.weight(.medium))
                    .padding(.bottom, 18)
            }
        }
        .frame(width: InterfaceMetrics.sidebarWidth)
        .background { NavigationSurface() }
        .overlay(alignment: .trailing) { Rectangle().fill(.separator).frame(width: 1) }
    }

    private func row(_ item: SectionItem) -> some View {
        Label(item.title(settings.language), systemImage: item.icon)
            .frame(minHeight: 30)
            .listRowSeparator(.hidden)
            .tag(item)
    }
}

struct ContentView: View {
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(selection: $model.selection, settings: settings)
            VStack(spacing: 0) {
                ScrollView {
                    Group {
                        switch model.selection {
                        case .overview: OverviewView(model: model)
                        case .dfu: DFUGuideView(model: model)
                        case .info: DeviceInfoView(model: model)
                        case .library: LibraryView(model: model)
                        case .downloads: DownloadsView(model: model)
                        case .restore: RecoveryView(model: model)
                        case .history: HistoryView(model: model)
                        case .settings: SettingsView(model: model)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(InterfaceMetrics.pagePadding)
                }
                .id(model.selection)
                StatusBar(model: model)
            }
        }
        .background { AppBackdrop() }
        .alert(
            "Target Mac DFU",
            isPresented: Binding(
                get: { model.lastError != nil },
                set: { if !$0 { model.lastError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { }
        } message: { Text(model.lastError ?? "") }
        .onChange(of: settings.firmwareSource) { model.invalidateCatalog() }
        .onChange(of: settings.includeBetaFirmwares) { model.invalidateCatalog() }
        .onChange(of: settings.localCatalogPath) { model.invalidateCatalog() }
        .onChange(of: settings.customFirmwareURL) { model.invalidateCatalog() }
        .onChange(of: settings.downloadDirectoryPath) {
            model.preflightChecks = []
            model.updateCacheSize()
        }
        .onChange(of: settings.demoMode) {
            guard !model.controlsLocked else { return }
            Task { await model.refreshDevice(silent: false) }
        }
        .onChange(of: settings.language) {
            guard !model.controlsLocked else { return }
            Task { await model.refreshDevice(silent: true) }
        }
    }
}

struct PageHeader: View {
    let title: String
    let subtitle: String
    var action: AnyView?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.largeTitle.weight(.semibold))
                if !subtitle.isEmpty { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer()
            action
        }
        .padding(.horizontal, 2)
    }
}

struct ToolSetupCard: View {
    @ObservedObject var model: AppModel
    var compact = false

    var body: some View {
        GlassCard {
            HStack(spacing: 16) {
                Image(systemName: model.cfgutilReady ? "checkmark.seal.fill" : "wrench.and.screwdriver.fill")
                    .font(.system(size: compact ? 30 : 38))
                    .foregroundStyle(model.cfgutilReady ? .green : .orange)
                    .frame(width: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                    if let path = model.toolStatus?.cfgutilPath, !path.isEmpty {
                        Text(path).font(.caption2.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                Spacer()
                if model.toolStatus == nil {
                    ProgressView().controlSize(.small)
                } else if !model.cfgutilReady {
                    Button(actionTitle, systemImage: model.toolStatus?.configuratorInstalled == true ? "arrow.up.forward.app" : "bag.fill") {
                        model.openConfiguratorSetup()
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button(L10n.text("Проверить снова", "Check Again", model.language), systemImage: "arrow.clockwise") {
                    model.checkToolchainNow()
                }
                Button(L10n.text("Инструкция Apple", "Apple instructions", model.language), systemImage: "questionmark.circle") { model.openConfiguratorHelp() }
                    .labelStyle(.iconOnly)
                    .help(L10n.text("Инструкция Apple", "Apple instructions", model.language))
            }
        }
    }

    private var title: String {
        if model.cfgutilReady { return L10n.text("Automation Tools готовы", "Automation Tools Ready", model.language) }
        if model.toolStatus?.configuratorInstalled == true {
            return L10n.text("Установите Automation Tools", "Install Automation Tools", model.language)
        }
        return L10n.text("Требуется Apple Configurator", "Apple Configurator Required", model.language)
    }

    private var detail: String {
        if model.cfgutilReady { return L10n.text("cfgutil найден — обнаружение DFU доступно.", "cfgutil found — DFU detection is available.", model.language) }
        if model.toolStatus?.configuratorInstalled == true {
            return L10n.text("Откройте Configurator → Install Automation Tools…, подтвердите пароль администратора.", "Open Configurator → Install Automation Tools… and approve the administrator prompt.", model.language)
        }
        return L10n.text(
            "Установите Apple Configurator из Mac App Store. Текущая версия требует macOS 15.7 или новее. Если установить её не получается, воспользуйтесь восстановлением через Finder.",
            "Install Apple Configurator from the Mac App Store. The current version requires macOS 15.7 or later. If you cannot install it, use Finder to recover the Mac.",
            model.language
        )
    }

    private var actionTitle: String {
        model.toolStatus?.configuratorInstalled == true
            ? L10n.text("Открыть Configurator", "Open Configurator", model.language)
            : L10n.text("Установить", "Install", model.language)
    }
}

struct OverviewView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: InterfaceMetrics.sectionSpacing) {
            PageHeader(
                title: L10n.text("Восстановление Mac", "Restore a Mac", model.language),
                subtitle: "",
                action: AnyView(Button(L10n.text("Проверить DFU", "Check DFU", model.language), systemImage: "arrow.clockwise") {
                    Task { await model.refreshDevice(silent: false) }
                }.disabled(model.controlsLocked))
            )

            if model.toolStatus != nil, !model.cfgutilReady, !model.settings.demoMode {
                ToolSetupCard(model: model, compact: true)
            }

            WorkflowProgressCard(model: model)
            GlassCard {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 32) {
                        DevicePortrait(model: model).frame(minWidth: 280)
                        PrimaryActionCard(model: model).frame(minWidth: 350, maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(spacing: 24) {
                        DevicePortrait(model: model)
                        PrimaryActionCard(model: model)
                    }
                }
            }

            if model.device != nil && model.sessionPhase != .completed {
                FirmwareList(model: model, compact: true)
            }
        }
    }
}

struct WorkflowProgressCard: View {
    @ObservedObject var model: AppModel

    private var currentStep: Int {
        model.workflowStep
    }

    var body: some View {
            HStack(spacing: 0) {
                step(1, L10n.text("Подключение", "Connect", model.language), "cable.connector")
                connector(after: 1)
                step(2, "DFU", "dot.radiowaves.left.and.right")
                connector(after: 2)
                step(3, "IPSW", "arrow.down.circle")
                connector(after: 3)
                step(4, "Restore", "arrow.triangle.2.circlepath")
            }.padding(.vertical, 6)
    }

    private func step(_ number: Int, _ title: String, _ icon: String) -> some View {
        let completed = number < currentStep || (number == 4 && model.sessionPhase == .completed)
        let active = number == currentStep && !completed
        return HStack(spacing: 8) {
            Image(systemName: completed ? "checkmark" : icon)
                .font(.callout.bold())
                .frame(width: 26, height: 26)
                .foregroundStyle(completed ? Color.green : active ? Color.accentColor : Color.secondary)
            Text(title).font(.callout.weight(active ? .semibold : .regular)).foregroundStyle(active ? .primary : .secondary)
        }
        .frame(minWidth: 88)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(number). \(title)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func connector(after number: Int) -> some View {
        Capsule()
            .fill(number < currentStep ? Color.green.opacity(0.65) : Color.secondary.opacity(0.18))
            .frame(maxWidth: .infinity, minHeight: 1, maxHeight: 1)
            .padding(.horizontal, 14)
    }
}

struct PrimaryActionCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
                VStack(alignment: .leading, spacing: 20) {
                    actionSummary
                    actionButton
                }
    }

    private var actionSummary: some View {
            VStack(alignment: .leading, spacing: 12) {
                    if let firmware = model.selectedFirmware, model.sessionPhase != .completed {
                        Text("macOS \(firmware.version) · \(firmware.build)").font(.headline)
                    } else {
                        Text(kicker).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    }
                    Text(title).font(.title.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(explanation).font(.body).foregroundStyle(.primary.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            }
    }

    private var actionButton: some View {
        Button(buttonTitle, systemImage: buttonIcon, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.controlsLocked)
    }

    private var kicker: String {
        if model.sessionPhase == .completed { return L10n.text("Restore завершён", "Restore complete", model.language) }
        if model.workflowStep == 2 { return L10n.text("Шаг 2 из 4", "Step 2 of 4", model.language) }
        if !model.dfuDetected { return L10n.text("Шаг 1 из 4", "Step 1 of 4", model.language) }
        if model.device == nil { return L10n.text("Нужен компонент Apple", "Apple component required", model.language) }
        if model.workflowStep == 3 { return L10n.text("Шаг 3 из 4", "Step 3 of 4", model.language) }
        return L10n.text("Готово к шагу 4", "Ready for step 4", model.language)
    }
    private var title: String {
        if model.sessionPhase == .completed { return model.status }
        if !model.dfuDetected { return L10n.text("Отправьте подключённый Mac в DFU", "Send the connected Mac to DFU", model.language) }
        if model.device == nil { return L10n.text("Установите Automation Tools", "Install Automation Tools", model.language) }
        if model.selectedFirmware == nil { return L10n.text("Выберите подходящую IPSW", "Choose a compatible IPSW", model.language) }
        return L10n.text("Проверьте прошивку", "Review your firmware", model.language)
    }
    private var explanation: String {
        if model.sessionPhase == .completed { return model.detail }
        if !model.dfuDetected {
            return L10n.text("Подключите Mac напрямую правильным USB-C портом. Приложение само отправит команду и проверит результат.", "Connect the Mac directly through the correct USB-C port. The app sends the command and verifies the result.", model.language)
        }
        if model.device == nil {
            return L10n.text("DFU уже подтверждён. Automation Tools нужны, чтобы прочитать модель и безопасно запустить Restore.", "DFU is already confirmed. Automation Tools are required to read the model and safely start Restore.", model.language)
        }
        if model.selectedFirmware == nil {
            return L10n.text("Каталог отфильтрован по точной модели подключённого Mac.", "The catalog is filtered for the exact connected Mac model.", model.language)
        }
        return L10n.text("Restore полностью сотрёт данные на подключённом Mac.", "Restore completely erases the connected Mac.", model.language)
    }
    private var buttonTitle: String {
        if model.sessionPhase == .completed { return L10n.text("Инструкция Apple", "Apple Instructions", model.language) }
        if !model.dfuDetected { return L10n.text("Отправить Mac в DFU", "Send Mac to DFU", model.language) }
        if model.device == nil { return L10n.text("Открыть настройки", "Open Settings", model.language) }
        if model.selectedFirmware == nil { return L10n.text("Открыть IPSW", "Open IPSW Library", model.language) }
        return L10n.text("Перейти к Restore", "Continue to Restore", model.language)
    }
    private var buttonIcon: String {
        if model.sessionPhase == .completed { return "book" }
        if !model.dfuDetected { return "power" }
        if model.device == nil { return "gearshape.fill" }
        if model.selectedFirmware == nil { return "books.vertical.fill" }
        return "arrow.right.circle.fill"
    }
    private func action() {
        if model.sessionPhase == .completed { model.openAppleDFUGuide() }
        else if !model.dfuDetected { model.enterDFU() }
        else if model.device == nil { model.selection = .settings }
        else if model.selectedFirmware == nil { model.selection = .library }
        else { model.selection = .restore; model.runPreflightNow() }
    }
}

// A quiet, device-first focal point. The badge reports evidence, not an animation.
struct DevicePortrait: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Image(systemName: "laptopcomputer")
                    .resizable().scaledToFit()
                    .foregroundStyle(.secondary)
                    .frame(width: 150, height: 96)
                Image(systemName: model.dfuDetected ? "checkmark.circle.fill" : "cable.connector")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(model.dfuDetected ? Color.green : Color.secondary)
                    .offset(y: -8)
            }
            .accessibilityHidden(true)
            Text(model.device == nil ? "Mac" : model.deviceName).font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Label(model.sessionPhase == .completed ? L10n.text("Restore завершён", "Restore complete", model.language) : model.dfuDetected ? "DFU" : L10n.text("Не подключён", "Disconnected", model.language),
                  systemImage: model.dfuDetected || model.sessionPhase == .completed ? "checkmark.circle.fill" : "circle.dashed")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color.primary.opacity(0.05), in: Capsule())
            if let device = model.device {
                Text("\(device.type)  ·  ECID \(device.maskedECID)")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary).textSelection(.enabled)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct DeviceSummaryCard: View {
    @ObservedObject var model: AppModel
    var body: some View {
        GlassCard {
            HStack(spacing: 16) {
                Image(systemName: model.device == nil ? "laptopcomputer.slash" : "laptopcomputer")
                    .resizable().scaledToFit().frame(width: 132, height: 92)
                    .symbolRenderingMode(.hierarchical).foregroundStyle(model.device == nil ? .gray : .blue)
                VStack(alignment: .leading, spacing: 9) {
                    Text(model.deviceName).font(.title3.bold())
                    Divider()
                    InfoRow(title: L10n.text("Модель", "Model", model.language), value: model.device?.type ?? "—")
                    InfoRow(title: "ECID", value: model.device?.maskedECID ?? "—")
                    InfoRow(
                        title: L10n.text("Режим", "Mode", model.language),
                        value: model.sessionPhase == .completed ? L10n.text("Restore завершён", "Restore complete", model.language) : model.device?.mode ?? L10n.text("Не подключён", "Disconnected", model.language),
                        accent: model.device == nil ? .secondary : .green
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .accessibilityElement(children: .combine)
    }
}

struct InfoRow: View {
    let title: String
    let value: String
    var accent: Color = .primary
    var body: some View {
        HStack {
            Text(title).font(.callout).foregroundStyle(.secondary).frame(width: 115, alignment: .leading)
            Text(value).foregroundStyle(accent).textSelection(.enabled)
            Spacer()
        }
    }
}

struct SafetyStepsCard: View {
    @ObservedObject var model: AppModel
    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: InterfaceMetrics.sectionSpacing) {
                Label(
                    model.device == nil
                        ? L10n.text("Ожидание Mac", "Waiting for Mac", model.language)
                        : "DFU Mode",
                    systemImage: model.device == nil ? "cable.connector" : "checkmark.circle.fill"
                )
                .font(.headline).foregroundStyle(model.device == nil ? Color.secondary : Color.green)
                step(1, L10n.text("Проверьте DFU-порт", "Check the DFU port", model.language), L10n.text("Откройте официальную таблицу Apple.", "Open Apple's official port table.", model.language))
                step(2, L10n.text("Нажмите «Отправить Mac в DFU»", "Choose Send Mac to DFU", model.language), L10n.text("Приложение отправит аппаратную команду.", "The app sends the hardware command.", model.language))
                step(3, L10n.text("Проверьте DFU", "Verify DFU", model.language), L10n.text("Дождитесь модели и последних цифр ECID.", "Wait for the model and final ECID digits.", model.language))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)").font(.caption.bold()).frame(width: 23, height: 23).background(.gray.opacity(0.22), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct FirmwareList: View {
    @ObservedObject var model: AppModel
    let compact: Bool

    private var visibleFirmwares: [Firmware] {
        guard compact, model.firmwares.count > 4 else { return model.firmwares }
        let first = Array(model.firmwares.prefix(4))
        guard let selected = model.selectedFirmware, !first.contains(selected) else { return first }
        return Array(first.prefix(3)) + [selected]
    }

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: InterfaceMetrics.controlSpacing) {
                HStack {
                    VStack(alignment: .leading) {
                        Text((model.settings.includeBetaFirmwares || model.settings.firmwareSource == .ipswBeta)
                            ? L10n.text("IPSW, включая beta", "IPSW, including beta", model.language)
                            : L10n.text("Доступные IPSW", "Available IPSW", model.language)).font(.title3.bold())
                        Text(model.settings.firmwareSource.title(model.language)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L10n.text("Обновить", "Refresh", model.language), systemImage: "arrow.clockwise") { model.refreshFirmwares() }
                        .disabled(model.controlsLocked || model.device == nil)
                }
                if model.firmwares.isEmpty {
                    ContentUnavailableView(
                        L10n.text("IPSW пока нет", "No IPSW yet", model.language),
                        systemImage: "externaldrive.badge.questionmark",
                        description: Text(model.device == nil
                            ? L10n.text("Сначала подключите Mac в DFU", "Connect a Mac in DFU first", model.language)
                            : L10n.text("Обновите каталог", "Refresh the catalog", model.language))
                    )
                    .frame(minHeight: compact ? 148 : 250)
                } else {
                    VStack(spacing: 5) {
                        ForEach(visibleFirmwares) { firmware in
                            FirmwareRow(model: model, firmware: firmware)
                        }
                    }
                    Divider()
                    HStack {
                        if compact && model.firmwares.count > 4 {
                            Button(SectionItem.library.title(model.language)) { model.selection = .library }
                        }
                        Spacer()
                        Button(L10n.text("Только скачать", "Download Only", model.language), systemImage: "arrow.down.circle") {
                            model.downloadOnly()
                        }
                        .disabled(model.selectedFirmware == nil || model.controlsLocked)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity)
    }
}

struct FirmwareRow: View {
    @ObservedObject var model: AppModel
    let firmware: Firmware
    var body: some View {
        let selected = model.selectedFirmware == firmware
        let local = model.isDownloaded(firmware)
        let size = firmware.size > 0 ? firmware.sizeText : L10n.text("Размер при загрузке", "Size on download", model.language)
        Button {
            model.selectedFirmware = firmware
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text("macOS \(firmware.version)").font(.headline)
                        if firmware.isBeta {
                            Text("BETA").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.orange.opacity(0.18), in: Capsule())
                        }
                    }
                    Text([firmware.build, firmware.date].filter { !$0.isEmpty }.joined(separator: " · ")).font(.callout).foregroundStyle(.primary.opacity(0.8))
                }
                Spacer()
                Text(size).font(.callout).monospacedDigit()
                Image(systemName: local ? "checkmark.icloud.fill" : "icloud.and.arrow.down")
                    .foregroundStyle(local ? Color.green : Color.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(selected ? Color.accentColor.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.controlsLocked)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("macOS \(firmware.version), \(firmware.build), \(size)")
        .accessibilityValue(local ? L10n.text("На диске", "On disk", model.language) : "")
    }
}

struct QuickRecoveryCard: View {
    @ObservedObject var model: AppModel
    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: InterfaceMetrics.controlSpacing) {
                Text(L10n.text("Следующее действие", "Next Action", model.language)).font(.title3.bold())
                Label(L10n.text("Restore — стереть и восстановить", "Restore — erase and reinstall", model.language), systemImage: "externaldrive.badge.xmark")
                    .font(.headline)
                Text(L10n.text("Полностью стирает Target Mac и восстанавливает его заново. Требует двойного подтверждения.", "Completely erases the target Mac and restores it. Requires double confirmation.", model.language))
                    .font(.caption).foregroundStyle(.red)
                Spacer()
                Button(L10n.text("Запустить Restore", "Start Restore", model.language), systemImage: "externaldrive.badge.xmark") { model.requestRecovery() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(!model.dfuDetected || model.device == nil || model.selectedFirmware == nil || model.controlsLocked)
                Button(L10n.text("Только скачать", "Download Only", model.language), systemImage: "arrow.down.to.line") { model.downloadOnly() }
                    .buttonStyle(.bordered).disabled(model.selectedFirmware == nil || model.controlsLocked)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct DFUGuideView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: InterfaceMetrics.sectionSpacing) {
            PageHeader(
                title: L10n.text("DFU одним нажатием", "One-Click DFU", model.language),
                subtitle: "",
                action: AnyView(Button(L10n.text("Проверить DFU", "Check DFU", model.language), systemImage: "arrow.clockwise") { model.checkDFUPresenceNow() }.disabled(model.controlsLocked))
            )
            GlassCard {
                HStack(spacing: 16) {
                    Image(systemName: model.dfuDetected ? "checkmark.circle.fill" : "bolt.horizontal.circle.fill")
                        .font(.system(size: 54))
                        .foregroundStyle(model.dfuDetected ? .green : .blue)
                    VStack(alignment: .leading, spacing: InterfaceMetrics.controlSpacing) {
                        Text(!model.dfuDetected
                            ? L10n.text("Автоматически отправить Mac в DFU", "Send Mac to DFU Automatically", model.language)
                            : L10n.text("Mac уже находится в DFU", "Mac Is Already in DFU", model.language))
                            .font(.title3.bold())
                        Text(L10n.text(
                            "Подключите Mac напрямую кабелем USB-C с передачей данных и зарядкой. Кабель Thunderbolt 3 не подходит. На Target Mac используйте DFU-порт из таблицы Apple. Для кнопки DFU нужен Host Mac с Apple silicon.",
                            "Connect the Macs directly with a USB-C cable that supports data and charging. Avoid Thunderbolt 3 cables. Use the target Mac's DFU port shown in Apple's table. One-click DFU requires an Apple silicon host.",
                            model.language
                        )).foregroundStyle(.secondary)
                        Text(L10n.text(
                            "Подключите Host Mac к питанию и интернету. На Target Mac освободите остальные USB-порты. Для питания ноутбука используйте MagSafe, если он есть.",
                            "Connect the host Mac to power and the internet. Unplug other USB devices from the target Mac. If the target laptop has MagSafe, use it for power.",
                            model.language
                        )).font(.callout).foregroundStyle(.secondary)
                        HStack {
                            Button(L10n.text("Отправить Mac в DFU", "Send Mac to DFU", model.language), systemImage: "power") { model.enterDFU() }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                                .disabled(model.controlsLocked || model.dfuDetected)
                            Button(L10n.text("Таблица DFU-портов Apple", "Apple DFU Port Table", model.language), systemImage: "safari") { model.openAppleDFUPortGuide() }
                            Button(L10n.text("Открыть Finder", "Open Finder", model.language), systemImage: "face.smiling") { model.openFinder() }
                        }
                        if model.sessionPhase == .enteringDFU {
                            ProgressView().controlSize(.small)
                        }
                        if model.sessionPhase == .enteringDFU || model.sessionPhase == .failed {
                            Text(model.detail).font(.callout)
                        }
                    }
                    Spacer()
                }
            }
            GlassCard {
                VStack(alignment: .leading, spacing: InterfaceMetrics.controlSpacing) {
                    Label(L10n.text("Запасной вариант: ручной вход в DFU", "Fallback: Manual DFU Entry", model.language), systemImage: "hand.raised.fill")
                        .font(.title3.bold())
                    Text(L10n.text(
                        "Если кнопка выше не сработала, используйте шаги для своей модели. На ноутбуке нажимайте клавиши на встроенной клавиатуре.",
                        "If the button above fails, follow the steps for your model. On a laptop, use the built-in keyboard.",
                        model.language
                    ))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .top, spacing: InterfaceMetrics.sectionSpacing) {
                        manualCard(
                            L10n.text("MacBook с Apple silicon", "Apple silicon MacBook", model.language),
                            L10n.text("1. Удерживайте Power/Touch ID до 10 секунд, пока Mac не выключится.\n2. Нажмите и отпустите Power, затем сразу зажмите вместе: левый Control, левый Option, правый Shift и Power.\n3. Держите все четыре клавиши около 10 секунд.\n4. Отпустите Control, Option и Shift, но продолжайте удерживать Power ещё до 10 секунд, пока DFU не появится в Finder.", "1. Hold Power/Touch ID for up to 10 seconds until the Mac turns off.\n2. Press and release Power, then immediately hold left Control, left Option, right Shift, and Power together.\n3. Hold all four for about 10 seconds.\n4. Release Control, Option, and Shift, but keep holding Power for up to 10 more seconds until DFU appears in Finder.", model.language)
                        )
                        manualCard(
                            L10n.text("MacBook с чипом T2", "T2 MacBook", model.language),
                            L10n.text("1. Удерживайте Power/Touch ID до 10 секунд, пока Mac не выключится.\n2. Нажмите и отпустите Power, затем сразу зажмите вместе: левый Control, левый Option, правый Shift и Power.\n3. Держите все четыре клавиши около 3 секунд, пока DFU не появится в Finder.", "1. Hold Power/Touch ID for up to 10 seconds until the Mac turns off.\n2. Press and release Power, then immediately hold left Control, left Option, right Shift, and Power together.\n3. Hold all four for about 3 seconds until DFU appears in Finder.", model.language)
                        )
                        manualCard(
                            L10n.text("Настольный Mac", "Desktop Mac", model.language),
                            L10n.text("1. Отключите Target Mac от питания.\n2. Нажмите и удерживайте кнопку Power.\n3. Не отпуская Power, подключите питание.\n4. Продолжайте удерживать Power до 10 секунд, пока DFU не появится в Finder.", "1. Unplug the target Mac from power.\n2. Press and hold Power.\n3. While holding Power, reconnect power.\n4. Keep holding Power for up to 10 seconds until DFU appears in Finder.", model.language)
                        )
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Text(L10n.text(
                        "Если Host Mac попросит разрешить подключение аксессуара, отпустите удерживаемые клавиши на Target Mac, разблокируйте Host Mac при необходимости и нажмите «Разрешить». В режиме DFU экран Target Mac остаётся чёрным.",
                        "If the host Mac asks to allow the accessory, release the keys you are holding on the target Mac, unlock the host Mac if needed, and click Allow. The target Mac screen stays blank in DFU.",
                        model.language
                    )).font(.callout).foregroundStyle(.secondary)
                    Link(L10n.text("Полная официальная инструкция Apple", "Full Official Apple Guide", model.language), destination: URL(string: "https://support.apple.com/108900")!)
                }
            }
        }
    }

    private func manualCard(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.headline)
            Text(text).font(.callout).foregroundStyle(.primary.opacity(0.8)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.7), in: RoundedRectangle(cornerRadius: InterfaceMetrics.innerCorner))
    }
}

struct DeviceInfoView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: InterfaceMetrics.sectionSpacing) {
            PageHeader(title: L10n.text("Устройство", "Device Info", model.language), subtitle: L10n.text("Сессия привязана к ECID; смена устройства блокирует операцию.", "The session is bound to ECID; a device change blocks the operation.", model.language), action: nil)
            DeviceSummaryCard(model: model)
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    Label(L10n.text("Правила безопасности", "Safety Rules", model.language), systemImage: "lock.shield.fill").font(.title3.bold())
                    Text(L10n.text("• Одно устройство на сессию.\n• Точная модель и ECID повторно проверяются перед RecoveryJob.\n• Потеря USB переводит процесс в детерминированное состояние Recovery Needed.\n• Чувствительный ECID маскируется в истории и support bundle.", "• One device per session.\n• Exact model and ECID are rechecked before RecoveryJob.\n• USB loss produces a deterministic Recovery Needed state.\n• Sensitive ECID is masked in history and support bundles.", model.language))
                        .textSelection(.enabled)
                }
            }
        }
    }
}

struct LibraryView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: InterfaceMetrics.sectionSpacing) {
            PageHeader(
                title: L10n.text("Библиотека IPSW", "IPSW Library", model.language),
                subtitle: L10n.text("Совместимые образы из выбранного каталога для определённой модели.", "Model-compatible images from the selected device catalog.", model.language),
                action: AnyView(HStack {
                    Button(L10n.text("Импорт IPSW", "Import IPSW", model.language), systemImage: "square.and.arrow.down") { model.importIPSW() }
                        .disabled(model.selectedFirmware == nil || model.controlsLocked)
                })
            )
            FirmwareList(model: model, compact: false)
            GlassCard {
                HStack {
                    Label(L10n.text("Приложение проверит манифест IPSW, а также размер и контрольную сумму, если они указаны в каталоге.", "The app checks the IPSW manifest and any size or checksum supplied by the catalog.", model.language), systemImage: "checkmark.seal.fill")
                    Spacer()
                    Text(model.lastCatalogRefresh?.formatted(date: .abbreviated, time: .shortened) ?? "—").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct DownloadsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var manager = DownloadManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: InterfaceMetrics.sectionSpacing) {
            PageHeader(
                title: L10n.text("Загрузки", "Downloads", model.language),
                subtitle: model.settings.downloadDirectoryPath,
                action: AnyView(Button(L10n.text("Показать в Finder", "Show in Finder", model.language), systemImage: "folder") { model.revealDownloads() })
            )
            GlassCard {
                VStack(alignment: .leading, spacing: InterfaceMetrics.controlSpacing) {
                    HStack {
                        Image(systemName: manager.phase == .completed ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                            .font(.system(size: 38)).foregroundStyle(manager.phase == .completed ? .green : .blue)
                        VStack(alignment: .leading) {
                            Text(manager.activeFirmware.map { "macOS \($0.version) (\($0.build))" } ?? L10n.text("Нет активной загрузки", "No active download", model.language)).font(.title3.bold())
                            Text(manager.activeFirmware?.filename ?? L10n.text("Выберите IPSW в библиотеке", "Choose an IPSW in the library", model.language)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(manager.speedText(model.language)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    if manager.phase == .idle {
                        Button(SectionItem.library.title(model.language), systemImage: SectionItem.library.icon) { model.selection = .library }
                    } else {
                        if manager.phase.isActive {
                            ProgressView(value: manager.phase == .validating ? nil : manager.progressValue)
                                .progressViewStyle(.linear)
                        }
                        transferStatus
                    }
                    HStack {
                        if manager.phase == .downloading {
                            Button(L10n.text("Пауза", "Pause", model.language), systemImage: "pause.fill") { manager.pause() }
                                .keyboardShortcut("p", modifiers: [.command])
                                .disabled(model.busy)
                        } else if manager.phase == .paused {
                            Button(L10n.text("Продолжить", "Resume", model.language), systemImage: "play.fill") { manager.resume() }
                                .buttonStyle(.borderedProminent).keyboardShortcut("p", modifiers: [.command])
                                .disabled(model.busy)
                        }
                        if manager.phase == .downloading || manager.phase == .paused {
                            Button(L10n.text("Отменить", "Cancel", model.language), systemImage: "xmark", role: .destructive) { model.cancelDownload() }
                                .disabled(model.busy)
                        }
                        Spacer()
                        Button(L10n.text("Изменить папку…", "Change Folder…", model.language), systemImage: "folder.badge.gearshape") { model.settings.chooseDownloadDirectory() }
                            .disabled(model.controlsLocked)
                    }
                }
                .frame(minHeight: 178)
            }
            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.text("Продолжение после перезапуска", "Resume after restart", model.language)).font(.headline)
                    Text(L10n.text("Если сервер поддерживает докачку, после перезапуска приложения можно продолжить с места остановки.", "If the server supports it, you can resume the download after reopening the app.", model.language)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var transferStatus: some View {
        HStack {
            Text(manager.progressText).monospacedDigit().font(.headline)
            Spacer()
            if let seconds = manager.estimatedSecondsRemaining, manager.phase == .downloading {
                Label(
                    L10n.text(
                        "Осталось примерно {time}",
                        "About {time} remaining",
                        model.language,
                        replacing: ["time": Self.duration(seconds)]
                    ),
                    systemImage: "clock"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            phaseText
        }
    }

    @ViewBuilder private var phaseText: some View {
        switch manager.phase {
        case .idle: Text(L10n.text("Ожидание", "Idle", model.language)).foregroundStyle(.secondary)
        case .downloading: Text(L10n.text("Скачивается", "Downloading", model.language)).foregroundStyle(.blue)
        case .paused: Text(L10n.text("Приостановлено", "Paused", model.language)).foregroundStyle(.orange)
        case .validating: Text(L10n.text("Проверка", "Validating", model.language)).foregroundStyle(.orange)
        case .completed: Text(L10n.text("Готово", "Complete", model.language)).foregroundStyle(.green)
        case .failed(let error): Text(error).foregroundStyle(.red).lineLimit(2)
        }
    }

    private static func duration(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: max(0, seconds)) ?? "—"
    }
}

struct RecoveryView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: InterfaceMetrics.sectionSpacing) {
            PageHeader(title: L10n.text("Restore", "Restore", model.language), subtitle: L10n.text("Полное стирание, повторная проверка ECID и двойное подтверждение.", "Full erase, ECID recheck, and double confirmation.", model.language), action: nil)
            HStack(alignment: .top, spacing: InterfaceMetrics.sectionSpacing) {
                GlassCard {
                    VStack(alignment: .leading, spacing: InterfaceMetrics.controlSpacing) {
                        Label(L10n.text("Restore — стереть и восстановить", "Restore — erase and reinstall", model.language), systemImage: "externaldrive.badge.xmark")
                            .font(.title3.bold()).foregroundStyle(.red)
                        Text(L10n.text("Все данные на Target Mac будут удалены. После Restore следуйте инструкциям на его экране; Mac с T2 может потребовать установки macOS через интернет-восстановление.", "All data on the target Mac will be erased. After Restore, follow its onscreen instructions; a T2 Mac may need macOS installation through Internet Recovery.", model.language))
                            .foregroundStyle(.secondary)
                        Button(L10n.text("Запустить Restore", "Start Restore", model.language), systemImage: "externaldrive.badge.xmark") { model.requestRecovery() }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                            .disabled(!model.dfuDetected || model.device == nil || model.selectedFirmware == nil || model.controlsLocked)
                    }
                }
                GlassCard {
                    VStack(alignment: .leading, spacing: InterfaceMetrics.controlSpacing) {
                        Text(L10n.text("Предварительная проверка", "Preflight", model.language)).font(.title3.bold())
                        if model.preflightRunning {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text(L10n.text("Проверяем готовность…", "Checking readiness…", model.language))
                            }
                        } else if model.preflightChecks.isEmpty {
                            check(model.device != nil, L10n.text("Устройство и ECID определены", "Device and ECID detected", model.language))
                            check(model.selectedFirmware != nil, L10n.text("Совместимая IPSW выбрана", "Compatible IPSW selected", model.language))
                            check(!model.downloads.phase.isActive, L10n.text("Нет другой активной загрузки", "No other active download", model.language))
                        } else {
                            ForEach(model.preflightChecks) { item in
                                HStack(alignment: .top, spacing: 9) {
                                    Image(systemName: item.state.icon)
                                        .foregroundStyle(color(for: item.state))
                                        .frame(width: 18)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title).font(.headline)
                                        Text(item.detail).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        Button(L10n.text("Проверить готовность", "Run Readiness Check", model.language), systemImage: "checkmark.shield") {
                            model.runPreflightNow()
                        }
                        .disabled(!model.dfuDetected || model.device == nil || model.selectedFirmware == nil || model.controlsLocked)
                        Divider()
                        Text(L10n.text("Во время активного RecoveryJob кнопка отмены намеренно отсутствует: cfgutil должен завершить безопасную точку сам.", "During an active RecoveryJob there is intentionally no cancel button; cfgutil must reach its own safe point.", model.language)).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(minWidth: 344)
                }
            }
            if model.isRecoveryRunning {
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(model.status, systemImage: "wrench.and.screwdriver.fill").font(.title3.bold())
                        ProgressView(value: model.recoveryProgress)
                        Text("\(Int(model.recoveryProgress * 100))% · \(model.recoveryStage.isEmpty ? model.detail : model.recoveryStage)").monospacedDigit()
                    }
                }
            }
            if model.sessionPhase == .completed || model.sessionPhase == .recoveryNeeded {
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(model.status, systemImage: model.sessionPhase == .completed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.title3.bold())
                        Text(model.detail).textSelection(.enabled)
                        Button(L10n.text("Инструкция Apple", "Apple Instructions", model.language)) { model.openAppleDFUGuide() }
                    }
                }
            }
        }
    }

    private func check(_ passed: Bool, _ text: String) -> some View {
        Label(text, systemImage: passed ? "checkmark.circle.fill" : "circle").foregroundStyle(passed ? .green : .secondary)
    }

    private func color(for state: CheckState) -> Color {
        switch state {
        case .passed: return .green
        case .warning: return .orange
        case .failed: return .red
        case .pending: return .secondary
        }
    }
}

struct HistoryView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var history = HistoryStore.shared
    var body: some View {
        VStack(alignment: .leading, spacing: InterfaceMetrics.sectionSpacing) {
            PageHeader(
                title: L10n.text("История", "History", model.language),
                subtitle: L10n.text("Локальная история операций с маскированным ECID.", "Local operation history with masked ECID.", model.language),
                action: AnyView(HStack {
                    Button(L10n.text("Support bundle", "Support Bundle", model.language), systemImage: "shippingbox") { model.exportSupportBundle() }
                    Button("CSV", systemImage: "tablecells") { model.exportHistoryCSV() }.disabled(history.records.isEmpty)
                    Button(L10n.text("Очистить", "Clear", model.language), role: .destructive) { history.clear() }.disabled(history.records.isEmpty)
                })
            )
            GlassCard {
                if history.records.isEmpty {
                    ContentUnavailableView(L10n.text("Операций пока нет", "No operations yet", model.language), systemImage: "clock", description: Text(L10n.text("Завершённые Restore появятся здесь.", "Completed Restore jobs appear here.", model.language))).frame(minHeight: 250)
                } else {
                    VStack(spacing: 6) {
                        ForEach(history.records) { record in
                            HStack(spacing: 12) {
                                Image(systemName: record.result == "success" ? "checkmark.circle.fill" : record.result == "running" ? "hourglass.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(record.result == "success" ? .green : record.result == "running" ? .orange : .red)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(record.operation.rawValue.capitalized) · \(record.deviceType)").font(.headline)
                                    Text("macOS \(record.firmwareVersion) (\(record.firmwareBuild)) · ECID \(record.maskedECID)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing) {
                                    Text(record.startedAt.formatted(date: .abbreviated, time: .shortened))
                                    Text(record.result).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(10).background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
            }
        }
    }
}

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general
    case firmware
    case support

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .firmware: return "externaldrive.fill"
        case .support: return "lifepreserver.fill"
        }
    }

    func title(_ language: AppLanguage) -> String {
        switch self {
        case .general: return L10n.text("Основные", "General", language)
        case .firmware: return L10n.text("Прошивки", "Firmware", language)
        case .support: return L10n.text("Помощь", "Support", language)
        }
    }
}

@MainActor
private final class SettingsSelection: ObservableObject {
    @Published var section: SettingsSection
    init(section: SettingsSection) { self.section = section }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var updateChecker: UpdateChecker
    @StateObject private var navigation: SettingsSelection

    init(model: AppModel) {
        self.model = model
        self._updateChecker = ObservedObject(wrappedValue: model.updateChecker)
        self._navigation = StateObject(wrappedValue: SettingsSelection(section: model.cfgutilReady ? .general : .support))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: InterfaceMetrics.sectionSpacing) {
            PageHeader(
                title: L10n.text("Настройки", "Settings", settings.language),
                subtitle: "",
                action: nil
            )
            Picker(SectionItem.settings.title(settings.language), selection: $navigation.section) {
                ForEach(SettingsSection.allCases) { item in
                    Label(item.title(settings.language), systemImage: item.icon).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 560)

            switch navigation.section {
            case .general: generalSettings
            case .firmware: firmwareSettings
            case .support: supportSettings
            }
        }
        .disabled(model.controlsLocked)
    }

    @ViewBuilder private var generalSettings: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: InterfaceMetrics.controlSpacing) {
                Label(L10n.text("Язык и поведение", "Language & Behavior", settings.language), systemImage: "character.bubble.fill").font(.title3.bold())
                HStack {
                    Text(L10n.text("Язык", "Language", settings.language))
                    Spacer()
                    Picker(L10n.text("Язык", "Language", settings.language), selection: $settings.language) {
                        ForEach(AppLanguage.allCases) { language in Text(language.title).tag(language) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 180)
                }
                Toggle(L10n.text("Автоматически обновлять каталог", "Automatically refresh catalog", settings.language), isOn: $settings.automaticCatalogRefresh)
            }
        }
        GlassCard {
            VStack(alignment: .leading, spacing: InterfaceMetrics.controlSpacing) {
                Label(L10n.text("Папка IPSW", "IPSW Folder", settings.language), systemImage: "folder.fill").font(.title3.bold())
                Text((settings.downloadDirectoryPath as NSString).abbreviatingWithTildeInPath)
                    .font(.callout).textSelection(.enabled).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                HStack {
                    Button(L10n.text("Выбрать папку…", "Choose Folder…", settings.language), systemImage: "folder.badge.gearshape") { settings.chooseDownloadDirectory(); model.updateCacheSize() }.disabled(model.downloads.phase.isActive)
                    Button(L10n.text("Открыть", "Open", settings.language)) { model.revealDownloads() }
                    Button(L10n.text("Сбросить", "Reset", settings.language)) { settings.resetDownloadDirectory(); model.updateCacheSize() }.disabled(model.downloads.phase.isActive)
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: model.cacheSize, countStyle: .file)).monospacedDigit().foregroundStyle(.secondary)
                }
                Divider()
                HStack {
                    Text(L10n.text("Лимит кэша", "Cache Limit", settings.language))
                    Slider(value: $settings.cacheLimitGB, in: 10...500, step: 10).frame(maxWidth: 330)
                    Text("\(Int(settings.cacheLimitGB)) GB").monospacedDigit().frame(width: 65)
                    Spacer()
                    Button(L10n.text("Очистить", "Clear", settings.language), systemImage: "trash", role: .destructive) { model.clearCache() }.disabled(model.downloads.phase.isActive)
                }
            }
        }
    }

    @ViewBuilder private var firmwareSettings: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: InterfaceMetrics.controlSpacing) {
                Label(L10n.text("Источник IPSW", "IPSW Source", settings.language), systemImage: "server.rack").font(.title3.bold())
                Picker(L10n.text("Каталог", "Catalog", settings.language), selection: $settings.firmwareSource) {
                    ForEach(FirmwareSourceKind.allCases) { source in Text(source.title(settings.language)).tag(source) }
                }.pickerStyle(.menu)
                firmwareSourceDescription
                if settings.firmwareSource == .ipswBeta {
                    Label(L10n.text("Beta-режим включён выбранным источником.", "Beta mode is enabled by this source.", settings.language), systemImage: "testtube.2").font(.caption).foregroundStyle(.orange)
                } else {
                    Toggle(L10n.text("Показывать beta/RC версии из каталога", "Show beta/RC versions from catalog", settings.language), isOn: $settings.includeBetaFirmwares)
                }
                HStack {
                    Button(L10n.text("Обновить каталог", "Refresh Catalog", settings.language), systemImage: "arrow.clockwise") { model.refreshFirmwares() }.disabled(model.device == nil || model.busy)
                    Spacer()
                    Link(L10n.text("Beta software Apple", "Apple Beta Software", settings.language), destination: URL(string: "https://developer.apple.com/support/install-beta")!)
                }
            }
        }
    }

    @ViewBuilder private var firmwareSourceDescription: some View {
        switch settings.firmwareSource {
        case .ipswMe:
            Text(L10n.text("Публичный каталог IPSW.me. Данные кэшируются на случай временного сбоя сети.", "Public IPSW.me catalog, cached for temporary network outages.", settings.language)).font(.caption).foregroundStyle(.secondary)
        case .ipswBeta:
            Text(L10n.text("Beta-каталог IPSWBeta.dev. Принимаются только ссылки Apple CDN.", "IPSWBeta.dev beta catalog. Only Apple CDN links are accepted.", settings.language)).font(.caption).foregroundStyle(.orange)
        case .customURL:
            TextField("https://firmware.example.com/catalog.json", text: $settings.customFirmwareURL).textFieldStyle(.roundedBorder)
            Text(L10n.text("Только HTTPS и совместимый JSON-каталог.", "HTTPS and a compatible JSON catalog are required.", settings.language)).font(.caption).foregroundStyle(.secondary)
        case .localCatalog:
            HStack {
                Text(settings.localCatalogPath.isEmpty ? L10n.text("Файл не выбран", "No file selected", settings.language) : settings.localCatalogPath).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.text("Выбрать JSON…", "Choose JSON…", settings.language), systemImage: "doc.badge.plus") { settings.chooseLocalCatalog() }
            }
        case .bundled:
            Text(L10n.text("Используется каталог, встроенный в приложение.", "Uses the catalog bundled with the app.", settings.language)).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var supportSettings: some View {
        if !model.cfgutilReady { ToolSetupCard(model: model) }
        GlassCard {
            VStack(alignment: .leading, spacing: InterfaceMetrics.controlSpacing) {
                Label(L10n.text("Безопасность и проверка", "Safety & Testing", settings.language), systemImage: "checkmark.shield.fill").font(.title3.bold())
                if model.cfgutilReady {
                    Label(L10n.text("Automation Tools готовы", "Automation Tools Ready", settings.language), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Label(L10n.text("Телеметрии и фоновой отправки данных нет", "No telemetry or background data uploads", settings.language), systemImage: "hand.raised.fill").foregroundStyle(.green)
                Toggle(L10n.text("Демо-режим без реального Mac", "Demo mode without a real Mac", settings.language), isOn: $settings.demoMode)
                Text(L10n.text("Демо-режим позволяет безопасно посмотреть весь интерфейс.", "Demo mode lets you safely explore the complete interface.", settings.language)).font(.caption).foregroundStyle(.secondary)
            }
        }
        GlassCard {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Target Mac DFU \(model.currentVersion)").font(.headline)
                    updateStatus
                    Toggle(L10n.text("Автоматически проверять новые версии", "Automatically check for updates", settings.language), isOn: $settings.automaticUpdateChecks)
                }
                Spacer()
                Button(L10n.text("Проверить обновления", "Check for Updates", settings.language), systemImage: "arrow.clockwise") { model.checkForUpdates() }.disabled(updateChecker.state == .checking)
                Button(L10n.text("Открыть журнал", "Open Log", settings.language), systemImage: "doc.text.magnifyingglass") {
                    NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/TargetMacDFU.log"))
                }
            }
        }
    }

    @ViewBuilder private var updateStatus: some View {
        switch updateChecker.state {
        case .idle:
            Text(L10n.text("Проверка обновлений ещё не выполнялась.", "Updates have not been checked yet.", settings.language))
                .font(.caption).foregroundStyle(.secondary)
        case .checking:
            Label(L10n.text("Проверяем GitHub Releases…", "Checking GitHub Releases…", settings.language), systemImage: "arrow.triangle.2.circlepath")
                .font(.caption).foregroundStyle(.secondary)
        case .current:
            Label(L10n.text("Установлена актуальная версия.", "You have the latest version.", settings.language), systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(.green)
        case .available(let version, _):
            Label(L10n.text("Доступна версия {version}.", "Version {version} is available.", settings.language, replacing: ["version": version]), systemImage: "arrow.down.circle.fill")
                .font(.caption).foregroundStyle(.blue)
            Button(L10n.text("Открыть", "Open", settings.language), systemImage: "arrow.up.right.square") {
                model.openAvailableUpdate()
            }
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(.orange).lineLimit(2)
        }
    }
}

struct StatusBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var downloads = DownloadManager.shared
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(color)
            if downloads.phase == .paused && !model.busy {
                Text(L10n.text("Приостановлено", "Paused", model.language)).font(.headline)
            } else if downloads.phase == .validating {
                Text(L10n.text("Проверка IPSW", "Validating IPSW", model.language)).font(.headline)
            } else if downloads.phase == .downloading {
                Text(L10n.text("Скачивается", "Downloading", model.language)).font(.headline)
            } else {
                Text(model.status).font(.headline)
            }
            if downloads.phase == .downloading {
                ProgressView(value: downloads.progressValue).frame(width: 150)
                Text(downloads.progressText).monospacedDigit().font(.caption)
            } else if model.isRecoveryRunning {
                ProgressView(value: model.recoveryProgress).frame(width: 150)
                Text("\(Int(model.recoveryProgress * 100))%").monospacedDigit().font(.caption)
            }
            Spacer()
            Text(downloads.phase.isActive || (downloads.phase == .paused && !model.busy) ? downloads.activeFirmware?.filename ?? "" : model.detail)
                .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 16).frame(height: 44).background(.ultraThinMaterial)
    }

    private var icon: String {
        switch model.sessionPhase {
        case .failed, .recoveryNeeded: return "exclamationmark.triangle.fill"
        case .downloading, .validating, .recovering, .detecting, .enteringDFU: return "hourglass"
        case .connected, .completed: return "checkmark.circle.fill"
        case .disconnected: return "circle.dashed"
        }
    }
    private var color: Color {
        switch model.sessionPhase {
        case .failed, .recoveryNeeded: return .red
        case .downloading, .validating, .recovering, .detecting, .enteringDFU: return .orange
        case .connected, .completed: return .green
        case .disconnected: return .secondary
        }
    }
}
