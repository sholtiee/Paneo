import SwiftUI
import UniformTypeIdentifiers

extension WorkspaceTrigger {
    var label: String {
        switch self {
        case .manual: paneText("Manually", "Вручную")
        case .connected: paneText("Display connected", "Подключение дисплея")
        case .disconnected: paneText("Display disconnected", "Отключение дисплея")
        case .wake: paneText("Wake from sleep", "Выход из сна")
        case .newWindow: paneText("Matching app opens a window", "Появление окна приложения")
        }
    }
}

private extension WorkspaceTitleRule {
    var label: String {
        switch self {
        case .any: paneText("Any title", "Любой заголовок")
        case .loose: paneText("Closest match", "Похожий")
        case .exact: paneText("Equals", "Совпадает")
        case .contains: paneText("Contains", "Содержит")
        case .regex: paneText("Regular expression", "Регулярное выражение")
        }
    }
}

private extension WorkspaceAnchor {
    var label: String {
        switch self {
        case .origin: paneText("Custom origin", "По координатам")
        case .centerOffset: paneText("Offset from center", "Смещение от центра")
        case .center: paneText("Center", "По центру")
        case .left: paneText("Left", "Слева")
        case .right: paneText("Right", "Справа")
        case .top: paneText("Top", "Сверху")
        case .bottom: paneText("Bottom", "Снизу")
        case .topLeft: paneText("Top left", "Слева сверху")
        case .topRight: paneText("Top right", "Справа сверху")
        case .bottomLeft: paneText("Bottom left", "Слева снизу")
        case .bottomRight: paneText("Bottom right", "Справа снизу")
        }
    }
}

extension WorkspaceStep {
    var summary: String {
        switch kind {
        case .restore: return paneText("Restore original", "Исходное положение")
        case .last: return paneText("Last position", "Предыдущее положение")
        case .place:
            let size = "\(width.isEmpty ? "–" : width) × \(height.isEmpty ? "–" : height)"
            return "\(anchor.label)  ·  \(size)"
        }
    }
}

@MainActor
struct WorkspaceEditor: View {
    @State var draft: WorkspaceProfile
    @State var original: WorkspaceProfile?
    @ObservedObject var store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @State private var entryID: UUID?
    @State private var options = false
    @State private var activeID: UUID?

    private var isLayout: Bool { draft.kind == .layout }
    private var index: Int { draft.entries.firstIndex { $0.id == entryID } ?? 0 }
    private var stale: Bool { store.archive.profiles.first { $0.id == draft.id } != original }
    private var valid: Bool {
        !stale && draft.valid && store.archive.uniqueName(draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                  kind: draft.kind, excluding: draft.id)
            == draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var entry: Binding<WorkspaceEntry> {
        let id = draft.entries[index].id
        return Binding(get: { draft.entries.first { $0.id == id } ?? draft.entries[0] },
                       set: { updated in
            if let i = draft.entries.firstIndex(where: { $0.id == id }) { draft.entries[i] = updated }
        })
    }

    private var selectedStep: Binding<WorkspaceStep> {
        let rule = entry
        let id = activeID
        return Binding(get: { rule.wrappedValue[editorStep: id] },
                       set: { rule.wrappedValue[editorStep: id] = $0 })
    }

    @ViewBuilder private var preview: some View {
        let rule = draft.entries[index]
        let step = selectedStep.wrappedValue
        let screens = store.displays
        if options {
            WorkspaceDiagram(entries: draft.entries, screens: screens, selected: rule.id)
        } else if step.kind == .place, let primary = screens.first {
            let sourceID = rule.alternates.first { $0.id == activeID }?.source
            let source = screens.first { $0.id == sourceID } ?? primary
            let display = WorkspaceDisplay.destination(step.destination, from: source, in: screens)
            let neighbors = draft.entries.compactMap { item -> WorkspaceStep? in
                guard item.id != rule.id, let first = item.steps.first,
                      WorkspaceDisplay.destination(first.destination, from: primary, in: screens).id == display.id
                else { return nil }
                return first
            }
            WorkspacePlacementView(step: selectedStep, display: display, neighbors: neighbors)
                .id(activeID ?? rule.id)
                .help(display.name)
        } else if step.kind == .place {
            WorkspaceDiagram(entries: draft.entries, screens: screens, selected: rule.id, override: step)
        } else {
            Label(step.summary, systemImage: "arrow.uturn.backward")
                .foregroundStyle(.secondary)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                TextField(paneText("Name", "Название"), text: $draft.name)
                    .font(.title3.weight(.semibold)).textFieldStyle(.roundedBorder)
                    .accessibilityLabel(paneText("Name", "Название"))
                if isLayout {
                    Picker("", selection: $options) {
                        Text(paneText("Windows", "Окна")).tag(false)
                        Text(paneText("Automation", "Автоматизация")).tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
            }.padding(16)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    preview
                        .frame(maxWidth: .infinity).frame(height: isLayout ? 143 : 168).padding(10)
                    Divider()
                    if isLayout {
                        entryList
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(paneText("Command sequence", "Последовательность")).font(.headline)
                            ScrollView {
                                VStack(alignment: .leading, spacing: 10) {
                                    ForEach(Array(draft.entries[0].steps.enumerated()), id: \.element.id) { i, step in
                                        Text("\(i + 1).  \(step.summary)").font(.callout)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .foregroundStyle((activeID ?? draft.entries[0].steps[0].id) == step.id ? Color.accentColor : Color.primary)
                                    }
                                }
                            }
                        }.padding(14)
                    }
                }
                .frame(width: 213)
                .background(.regularMaterial)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if options {
                            automation
                        } else {
                            WorkspaceRuleEditor(entry: entry, isLayout: isLayout,
                                                screens: store.displays, activeID: $activeID, step: selectedStep)
                                .id(draft.entries[index].id)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
                }
            }
            Divider()
            HStack {
                if stale {
                    Text(paneText("This layout changed. Reopen it to review the current version.",
                                  "Раскладка изменилась. Откройте её заново для проверки."))
                        .font(.caption).foregroundStyle(.secondary)
                } else if !valid {
                    Text(draft.valid ? paneText("Choose a unique name.", "Выберите другое имя.")
                                     : paneText("Check the name, values and title rules.", "Проверьте название, размеры и условия."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(paneText("Cancel", "Отмена")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(paneText("Save", "Сохранить")) {
                    if store.save(draft, replacing: original) { dismiss() }
                }.keyboardShortcut(.defaultAction).disabled(!valid)
            }.padding(14)
        }
        .frame(width: 670, height: 525)
        .onAppear { entryID = draft.entries.first?.id }
        .onChange(of: entryID) { _, _ in activeID = nil; options = false }
    }

    private var entryList: some View {
        VStack(spacing: 0) {
            List(selection: $entryID) {
                ForEach(draft.entries) { rule in
                    HStack(spacing: 8) {
                        Image(systemName: rule.valid ? "macwindow" : "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(rule.appName.isEmpty ? paneText("Any application", "Любое приложение") : rule.appName)
                                .lineLimit(1).fontWeight(.medium)
                            Text(rule.title.isEmpty || rule.rule == .any ? rule.steps.first?.summary ?? "" : rule.title)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }.tag(rule.id).padding(.vertical, 3)
                }.onMove { draft.entries.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden)
            Divider()
            HStack(spacing: 12) {
                Button {
                    let rule = WorkspaceEntry()
                    draft.entries.append(rule)
                    entryID = rule.id
                } label: { Label(paneText("Add window rule", "Добавить правило"), systemImage: "plus") }
                Button {
                    var rule = draft.entries[index]
                    rule.id = UUID()
                    draft.entries.append(rule)
                    entryID = rule.id
                } label: { Label(paneText("Duplicate rule", "Копировать правило"), systemImage: "plus.square.on.square") }
                Spacer()
                Button {
                    let i = index
                    draft.entries.remove(at: i)
                    entryID = draft.entries[min(i, draft.entries.count - 1)].id
                } label: { Label(paneText("Remove rule", "Удалить правило"), systemImage: "minus") }
                    .disabled(draft.entries.count < 2)
            }.labelStyle(.iconOnly).buttonStyle(.borderless).padding(12)
        }
    }

    private var automation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(paneText("Automation on this Mac", "Автоматизация на этом Mac")).font(.headline)
            Text(paneText("Triggers, opening, raising and hiding apps are local. Enable them here after importing a layout or receiving a changed version from another Mac.",
                          "Триггеры, запуск, вывод на передний план и скрытие приложений действуют только на этом Mac. Включите их здесь после импорта или изменения раскладки на другом Mac."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker(paneText("When", "Событие"), selection: $draft.trigger) {
                ForEach(WorkspaceTrigger.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if draft.trigger == .connected || draft.trigger == .disconnected {
                Picker(paneText("Display", "Дисплей"), selection: $draft.triggerDisplay) {
                    Text(paneText("Any display", "Любой дисплей")).tag("")
                    DisplayOptions(screens: store.displays, key: draft.triggerDisplay, name: draft.triggerDisplayName)
                }.onChange(of: draft.triggerDisplay) { _, id in
                    draft.triggerDisplayName = store.displays.first { $0.id == id }?.name ?? ""
                }
            }
            Divider()
            Text(paneText("Window matching", "Отбор окон")).font(.headline)
            Toggle(paneText("Only the frontmost application", "Только активное приложение"), isOn: $draft.frontmost)
            Toggle(paneText("Apply each rule to all matching windows", "Применять правило ко всем подходящим окнам"),
                   isOn: $draft.allMatches)
            Divider()
            Text(paneText("Applications", "Приложения")).font(.headline)
            Toggle(paneText("Launch closed apps and restore minimized windows", "Открывать приложения и разворачивать свёрнутые окна"),
                   isOn: $draft.launch)
            Toggle(paneText("Bring matching windows forward", "Выводить окна на передний план"), isOn: $draft.raise)
            Toggle(paneText("Hide other applications", "Скрывать остальные приложения"), isOn: $draft.hideOthers)
                .disabled(draft.frontmost)
            Text(paneText("If a saved display is unavailable, the window stays on its current display.",
                          "Если сохранённый дисплей недоступен, окно останется на текущем дисплее."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}


@MainActor
private struct WorkspaceRuleEditor: View {
    @Binding var entry: WorkspaceEntry
    let isLayout: Bool
    var screens: [WorkspaceDisplay]
    @Binding var activeID: UUID?
    @Binding var step: WorkspaceStep

    private var apps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid() && $0.bundleIdentifier != nil
        }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            if isLayout {
                application
                Divider()
            }
            HStack(spacing: 8) {
                Picker(paneText("Step", "Шаг"), selection: Binding(get: { activeID ?? entry.steps[0].id },
                                                                      set: { activeID = $0 })) {
                    ForEach(Array(entry.steps.enumerated()), id: \.element.id) { index, item in
                        Text(index == 0 ? paneText("First press", "Первое нажатие")
                             : paneText("Press \(index + 1)", "Нажатие \(index + 1)")).tag(item.id)
                    }
                    ForEach(entry.alternates) { item in
                        Text(paneText("From ", "С дисплея: ") + item.displayName).tag(item.id)
                    }
                }
                Menu {
                    Button(paneText("Add a position", "Добавить позицию")) { appendStep(.place) }
                    Button(paneText("Restore original", "Вернуть исходное положение")) { appendStep(.restore) }
                    Button(paneText("Last position", "Предыдущее положение")) { appendStep(.last) }
                    Divider()
                    Menu(paneText("Alternate first step on…", "Другой первый шаг на…")) {
                        ForEach(screens) { display in
                            Button(display.name) {
                                let item = WorkspaceAlternate(source: display.id, displayName: display.name, step: entry.steps[0])
                                entry.alternates.append(item)
                                activeID = item.id
                            }.disabled(entry.alternates.contains { $0.source == display.id })
                        }
                    }
                } label: { Label(paneText("Add step", "Добавить шаг"), systemImage: "plus") }
                .fixedSize()
                if activeID != nil && activeID != entry.steps[0].id {
                    Button {
                        let id = activeID
                        activeID = entry.steps[0].id
                        entry.steps.removeAll { $0.id == id }
                        entry.alternates.removeAll { $0.id == id }
                    } label: { Label(paneText("Remove step", "Удалить шаг"), systemImage: "minus") }.labelStyle(.iconOnly)
                }
            }
            if step.kind == .place {
                StepForm(step: $step, screens: screens).id(activeID)
            } else {
                Label(step.summary, systemImage: "arrow.uturn.backward")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func appendStep(_ kind: WorkspaceStepKind) {
        var item = entry.steps[0]
        item.id = UUID()
        item.kind = kind
        entry.steps.append(item)
        activeID = item.id
    }

    private var application: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(paneText("Application", "Приложение")).fontWeight(.medium)
                Spacer()
                Menu {
                    Button(paneText("Any application", "Любое приложение")) {
                        entry.bundle = ""
                        entry.appName = ""
                    }
                    Divider()
                    ForEach(apps, id: \.processIdentifier) { app in
                        Button(app.localizedName ?? app.bundleIdentifier ?? "") {
                            entry.bundle = app.bundleIdentifier ?? ""
                            entry.appName = app.localizedName ?? entry.bundle
                        }
                    }
                    Divider()
                    Button(paneText("Choose application…", "Выбрать приложение…")) {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.application]
                        panel.directoryURL = URL(fileURLWithPath: "/Applications")
                        guard panel.runModal() == .OK, let url = panel.url,
                              let bundle = Bundle(url: url)?.bundleIdentifier,
                              bundle != Bundle.main.bundleIdentifier else { return }
                        entry.bundle = bundle
                        entry.appName = url.deletingPathExtension().lastPathComponent
                    }
                } label: {
                    Text(entry.appName.isEmpty ? paneText("Any application", "Любое приложение") : entry.appName)
                        .lineLimit(1)
                }.frame(maxWidth: 235)
            }
            Picker(paneText("Window title", "Заголовок"), selection: $entry.rule) {
                ForEach(WorkspaceTitleRule.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if entry.rule != .any {
                TextField(paneText("Window title or pattern", "Заголовок или шаблон"), text: $entry.title)
                    .textFieldStyle(.roundedBorder)
            }
        }
    }
}

private struct DisplayOptions: View {
    let screens: [WorkspaceDisplay]
    let key: String
    let name: String
    var body: some View {
        ForEach(Array(screens.enumerated()), id: \.element.id) { index, screen in
            Text("\(index + 1) · \(screen.name)").tag(screen.id)
        }
        if !key.isEmpty && !["current", "next", "previous"].contains(key) && !key.hasPrefix("#")
            && !screens.contains(where: { $0.id == key }) {
            Text(name + paneText(" (offline)", " (отключён)")).tag(key)
        }
    }
}

private struct StepForm: View {
    @Binding var step: WorkspaceStep
    var screens: [WorkspaceDisplay]
    private var presets: [(String, WorkspaceAnchor, String, String)] {
        [
            (paneText("Maximize", "Развернуть"), .center, "1", "1"),
            (paneText("Left half", "Левая половина"), .left, "1/2", "1"),
            (paneText("Right half", "Правая половина"), .right, "1/2", "1"),
            (paneText("Top half", "Верхняя половина"), .top, "1", "1/2"),
            (paneText("Bottom half", "Нижняя половина"), .bottom, "1", "1/2"),
            (paneText("Left third", "Левая треть"), .left, "1/3", "1"),
            (paneText("Center third", "Средняя треть"), .center, "1/3", "1"),
            (paneText("Right third", "Правая треть"), .right, "1/3", "1"),
            (paneText("Left two thirds", "Две трети слева"), .left, "2/3", "1"),
            (paneText("Right two thirds", "Две трети справа"), .right, "2/3", "1"),
            (paneText("Centered", "По центру"), .center, "2/3", "80%")
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker(paneText("Position", "Позиция"), selection: $step.anchor) {
                    ForEach(WorkspaceAnchor.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Menu(paneText("Presets", "Шаблоны")) {
                    ForEach(presets.indices, id: \.self) { i in
                        let preset = presets[i]
                        Button(preset.0) {
                            step.anchor = preset.1
                            step.width = preset.2
                            step.height = preset.3
                            step.x = ""
                            step.y = ""
                        }
                    }
                }.fixedSize()
            }
            Picker(paneText("Display", "Дисплей"), selection: $step.destination) {
                Text(paneText("Current", "Текущий")).tag("current")
                Text(paneText("Next", "Следующий")).tag("next")
                Text(paneText("Previous", "Предыдущий")).tag("previous")
                Divider()
                DisplayOptions(screens: screens, key: step.destination, name: step.displayName)
                Divider()
                ForEach(1...max(4, screens.count), id: \.self) { i in
                    Text(paneText("Display #\(i)", "Дисплей № \(i)")).tag("#\(i)")
                }
            }.onChange(of: step.destination) { _, key in
                step.displayName = screens.first { $0.id == key }?.name ?? ""
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text(paneText("Width", "Ширина"))
                    field($step.width)
                    Text(paneText("Height", "Высота"))
                    field($step.height)
                }
                if step.anchor == .origin || step.anchor == .centerOffset {
                    GridRow {
                        Text("X")
                        field($step.x)
                        Text("Y")
                        field($step.y)
                    }
                }
            }
            Text(paneText("Use 50%, 1/2 or 800 pt. Leave a size blank to keep it. X and Y start at the top left.",
                          "Например: 50%, 1/2 или 800 pt. Пустое поле сохраняет размер. Начало координат — вверху слева."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field(_ value: Binding<String>) -> some View {
        TextField(paneText("Keep", "Как есть"), text: value)
            .textFieldStyle(.roundedBorder).monospacedDigit()
    }
}
