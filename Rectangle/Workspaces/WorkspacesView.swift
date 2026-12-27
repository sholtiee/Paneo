import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct WorkspacesView: View {
    @ObservedObject private var store = WorkspaceStore.shared
    @State private var kind = WorkspaceProfile.Kind.layout
    @State private var query = ""
    @State private var editor: WorkspaceProfile?
    @State private var deleting: WorkspaceProfile?

    private var isLayout: Bool { kind == .layout }
    private var results: [WorkspaceProfile] {
        store.archive.profiles.filter { profile in
            profile.kind == kind && (query.isEmpty || profile.name.localizedCaseInsensitiveContains(query)
                || profile.entries.contains { $0.appName.localizedCaseInsensitiveContains(query)
                    || $0.title.localizedCaseInsensitiveContains(query) })
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("", selection: $kind) {
                    Text(paneText("Layouts", "Раскладки")).tag(WorkspaceProfile.Kind.layout)
                    Text(paneText("Positions", "Позиции")).tag(WorkspaceProfile.Kind.custom)
                }
                .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 240)
                Spacer(minLength: 0)
                Menu {
                    Button(paneText("All displays", "Все дисплеи")) { store.capture() }
                    ForEach(store.displays) { screen in
                        Button(screen.name) { store.capture(display: screen.id) }
                    }
                    Divider()
                    Button(paneText("Front window as a position", "Позиция активного окна")) {
                        store.capture(display: nil, custom: true)
                    }
                    Divider()
                    Toggle(paneText("Scale with display size", "Учитывать размер дисплея"), isOn: $store.proportional)
                } label: {
                    Label(paneText("Capture", "Снимок"), systemImage: "camera")
                } primaryAction: {
                    store.capture(display: nil, custom: !isLayout)
                }
                .fixedSize().disabled(store.busy)
                Button(action: create) {
                    Label(isLayout ? paneText("New layout", "Новая раскладка") : paneText("New position", "Новая позиция"),
                          systemImage: "plus")
                }.buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20).padding(.top, 16)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(paneText("Search by name, app or window title", "Поиск по названию, приложению или окну"), text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(8).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            if results.isEmpty {
                emptyView.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(results) { profile in
                            row(profile)
                            Divider().padding(.leading, 108)
                        }
                    }
                }
            }
            Divider()
            footer
        }
        .onChange(of: kind) { _, _ in query = "" }
        .onChange(of: store.selection, initial: true) { _, id in
            if let item = store.archive.profiles.first(where: { $0.id == id }) {
                kind = item.kind
                query = ""
            }
        }
        .sheet(item: $editor) { profile in
            WorkspaceEditor(draft: profile, original: store.archive.profiles.contains(where: { $0.id == profile.id }) ? profile : nil, store: store)
        }
        .alert(paneText("Delete “\(deleting?.name ?? "")”?", "Удалить «\(deleting?.name ?? "")»?"),
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { profile in
            Button(paneText("Delete", "Удалить"), role: .destructive) { store.remove(profile.id) }
            Button(paneText("Cancel", "Отмена"), role: .cancel) {}
        }
    }

    private func create() {
        let base = isLayout ? paneText("Workspace", "Раскладка") : paneText("Position", "Позиция")
        editor = WorkspaceProfile(kind: kind, name: store.archive.uniqueName(base, kind: kind),
                                  entries: [WorkspaceEntry()])
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            if query.isEmpty {
                WorkspaceDiagram(entries: isLayout ? WorkspaceDiagram.example : [WorkspaceEntry()],
                                 screens: store.displays)
                    .frame(width: 156, height: 92).padding(.bottom, 4)
                Text(isLayout ? paneText("Keep a workspace ready", "Сохраните расположение окон")
                              : paneText("Choose a size and position", "Настройте размер и позицию"))
                    .font(.title3.weight(.semibold))
                Text(isLayout
                     ? paneText("Capture visible windows across displays, then restore them together.",
                                "Сохраните видимые окна на всех дисплеях и возвращайте их на место одним действием.")
                     : paneText("Use percentages, fractions or points. Add a second step to cycle between sizes.",
                                "Задайте проценты, дроби или пункты. Добавьте второй шаг для смены размера."))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
                Button(isLayout ? paneText("Capture all displays", "Сохранить все дисплеи")
                                : paneText("Create a position", "Создать позицию")) {
                    if isLayout { store.capture() } else { create() }
                }.disabled(store.busy).padding(.top, 2)
            } else {
                Image(systemName: "magnifyingglass").font(.title).foregroundStyle(.secondary)
                Text(paneText("No matches", "Ничего не найдено")).font(.headline)
                Button(paneText("Clear search", "Очистить поиск")) { query = "" }
            }
        }.padding(16)
    }

    private func row(_ profile: WorkspaceProfile) -> some View {
        HStack(spacing: 14) {
            WorkspaceDiagram(entries: profile.entries, screens: store.displays).frame(width: 74, height: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(profile.name).font(.headline).lineLimit(1)
                if profile.kind == .layout {
                    let apps = profile.entries.map { $0.appName.isEmpty ? paneText("Any app", "Любое приложение") : $0.appName }
                    Text(apps.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                } else if let entry = profile.entries.first, let step = entry.steps.first {
                    Text(step.summary + (entry.steps.count > 1 ? "  ·  ×\(entry.steps.count)" : ""))
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 2)
            if profile.trigger != .manual {
                Image(systemName: "bolt.fill").foregroundStyle(.secondary).help(profile.trigger.label)
            }
            Button {
                if profile.kind == .layout { store.runLayout(named: profile.name) }
                else { store.runCustom(named: profile.name) }
            } label: {
                Label(paneText("Apply", "Применить"), systemImage: "play.fill")
            }.disabled(store.busy)
            Button { editor = profile } label: {
                Label(paneText("Edit", "Изменить"), systemImage: "pencil")
            }.labelStyle(.iconOnly)
            Menu {
                Button(paneText("Duplicate", "Создать копию")) {
                    var copy = profile.portable
                    copy.id = UUID()
                    copy.name = store.archive.uniqueName(copy.name, kind: copy.kind)
                    for i in copy.entries.indices { copy.entries[i].id = UUID() }
                    editor = copy
                }
                Button(paneText("Delete…", "Удалить…"), role: .destructive) { deleting = profile }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .contentShape(Rectangle()).onTapGesture(count: 2) { editor = profile }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Menu {
                Button(paneText("Import JSON…", "Импорт JSON…")) { store.importFile() }
                Button(paneText("Export JSON…", "Экспорт JSON…")) { store.exportFile() }
                    .disabled(store.archive.profiles.isEmpty)
                Divider()
                if let folder = store.syncFolder {
                    Button(paneText("Sync now", "Синхронизировать")) { store.synchronize() }
                    Button(paneText("Show sync folder", "Открыть папку")) { NSWorkspace.shared.open(folder) }
                    Button(paneText("Stop syncing", "Отключить синхронизацию")) { store.configureSync() }
                } else {
                    Button(paneText("Sync via iCloud Drive…", "Синхронизация через iCloud Drive…")) { store.configureSync() }
                }
            } label: {
                Label(paneText("Transfer & sync", "Перенос и синхронизация"),
                      systemImage: store.syncFolder == nil ? "arrow.up.arrow.down" : "icloud.fill")
            }.fixedSize()
            Spacer(minLength: 2)
            if store.busy { ProgressView().controlSize(.small) }
            Text(store.message).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                .multilineTextAlignment(.trailing).help(store.message)
        }.padding(.horizontal, 20).padding(.vertical, 12).background(.bar)
    }
}

/// A miniature of each target display. The same geometry drives preview and AX placement.
struct WorkspaceDiagram: View {
    var entries: [WorkspaceEntry]
    var screens: [WorkspaceDisplay]
    var selected: UUID?
    var override: WorkspaceStep?
    static let example = [
        WorkspaceEntry(steps: [WorkspaceStep(anchor: .left, width: "3/5", height: "1")]),
        WorkspaceEntry(steps: [WorkspaceStep(anchor: .topRight, width: "2/5", height: "1/2")]),
        WorkspaceEntry(steps: [WorkspaceStep(anchor: .bottomRight, width: "2/5", height: "1/2")])
    ]

    private var steps: [(UUID, WorkspaceStep, WorkspaceDisplay)] {
        let source = screens.first ?? WorkspaceDisplay(id: "", name: "", frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        return entries.compactMap { entry in
            guard let step = (entry.id == selected ? override : nil) ?? entry.steps.first else { return nil }
            let display = WorkspaceDisplay.destination(step.destination, from: source, in: screens)
            return (entry.id, step, display)
        }
    }

    var body: some View {
        Canvas { context, size in
            let items = steps
            var seen = Set<String>()
            let used = items.map { $0.2 }.filter { seen.insert($0.id).inserted }
            guard !used.isEmpty else { return }
            let slot = size.width / CGFloat(used.count)
            for (index, display) in used.enumerated() {
                let frame = display.frame
                let scale = min(max(1, slot - 6) / frame.width, max(1, size.height - 4) / frame.height)
                let origin = CGPoint(x: CGFloat(index) * slot + (slot - frame.width * scale) / 2,
                                     y: (size.height - frame.height * scale) / 2)
                let area = CGRect(origin: origin, size: CGSize(width: frame.width * scale, height: frame.height * scale))
                let screen = Path(roundedRect: area, cornerRadius: 4)
                context.fill(screen, with: .color(.secondary.opacity(0.065)))
                context.stroke(screen, with: .color(.secondary.opacity(0.45)), lineWidth: 1)
                let visible = items.filter { $0.2.id == display.id }
                for (id, step, _) in visible.reversed().sorted(by: { $0.0 != selected && $1.0 == selected }) {
                    let rect = step.frame(current: frame.insetBy(dx: frame.width / 6, dy: frame.height / 6), in: frame)
                    let box = CGRect(x: origin.x + (rect.minX - frame.minX) * scale,
                                     y: origin.y + (rect.minY - frame.minY) * scale,
                                     width: rect.width * scale, height: rect.height * scale)
                    guard box.width > 3, box.height > 3 else { continue }
                    let shape = Path(roundedRect: box.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 2)
                    let color = id == selected || selected == nil ? Color.accentColor : .secondary
                    context.fill(shape, with: .color(color.opacity(id == selected ? 0.32 : 0.16)))
                    context.stroke(shape, with: .color(color.opacity(0.78)), lineWidth: id == selected ? 1.5 : 1)
                }
            }
        }.accessibilityLabel(paneText("Layout preview", "Предпросмотр раскладки"))
    }
}
