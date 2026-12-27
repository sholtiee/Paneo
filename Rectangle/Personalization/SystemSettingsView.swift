import SwiftUI

struct SystemSettingsView: View {
    @ObservedObject private var store = DesktopSettingsStore.shared
    @Environment(\.openURL) private var openURL
    @State private var restoring = false
    var body: some View {
        Form {
            Section(paneText("Appearance", "Внешний вид")) {
                link(paneText("Theme, accent and highlight", "Тема, акцент и выделение"), "paintpalette", "com.apple.Appearance-Settings.extension")
                link(paneText("Transparency and motion", "Прозрачность и движение"), "circle.lefthalf.filled", "com.apple.Accessibility-Settings.extension?Display")
                link(paneText("Desktop, Dock and Stage Manager", "Рабочий стол, Dock и Постановщик"), "macwindow", "com.apple.Desktop-Settings.extension")
            }
            Section {
                Toggle(paneText("Experimental preferences", "Экспериментальные настройки"),
                       isOn: Binding(get: { store.enabled }, set: store.setEnabled))
                Text(paneText("These affect this macOS account. Review each change within 15 seconds. Some changes appear only when Finder or Dock next starts.",
                              "Настройки действуют на эту учётную запись macOS. На подтверждение есть 15 секунд. Часть изменений появится при следующем запуске Finder или Dock."))
                    .font(.callout).foregroundStyle(.secondary)
                if !store.journal.original.isEmpty {
                    Button(paneText("Restore original settings…","Вернуть исходные настройки…")) { restoring = true }
                }
            }
            if store.enabled {
                ForEach(DesktopOption.Group.allCases, id:\.self) { group in
                    let options = DesktopOption.allCases.filter { $0.group == group && $0.available }
                    if !options.isEmpty {
                        Section(group.title) {
                            ForEach(options) { option in control(option) }
                        }.disabled(store.trial)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { store.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.refresh() }
        .safeAreaInset(edge:.bottom) {
            if !store.message.isEmpty || !store.changes.isEmpty {
                VStack(spacing:0) {
                    Divider()
                    HStack {
                        Text(store.message).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        if !store.changes.isEmpty {
                            Button(paneText("Discard","Сбросить")) { store.discard() }
                            Button(paneText("Try for 15 seconds","Проба на 15 секунд")) { store.applyPreset(store.changes) }
                                .buttonStyle(.borderedProminent)
                        }
                    }.padding(16)
                }.background(.bar)
            }
        }
        .confirmationDialog(paneText("Restore the original macOS preferences?", "Вернуть исходные настройки macOS?"), isPresented: $restoring) {
            Button(paneText("Restore","Восстановить")) { store.restore() }
        } message: {
            Text(paneText("Settings changed outside Paneo will be kept.", "Параметры, изменённые вне Paneo, останутся нетронутыми."))
        }
    }

    private func link(_ title: String, _ symbol: String, _ pane: String) -> some View {
        Button {
            if let url = URL(string: "x-apple.systempreferences:" + pane) { openURL(url) }
        } label: {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Image(systemName: "arrow.up.forward").foregroundStyle(.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func control(_ option: DesktopOption) -> some View {
        let value = store.value(option)
        if let range = option.range {
            let number = (value as? NSNumber)?.doubleValue ?? range.lowerBound
            let change = Binding<Double>(get: {number}, set: { store.edit(option,$0) })
            LabeledContent(option.name) {
                Slider(value:change, in:range, step:option == .delay ? 0.1 : 1)
                    .frame(maxWidth:200).accessibilityLabel(option.name)
                Text(number, format:.number.precision(.fractionLength(option == .delay ? 1 : 0)))
                    .monospacedDigit().frame(minWidth:42,alignment:.trailing)
            }
        } else if !option.choices.isEmpty {
            Picker(option.name, selection:Binding(get:{value as? String ?? ""},set:{store.edit(option,$0)})) {
                ForEach(option.choices,id:\.0) { choice in Text(choice.1).tag(choice.0) }
            }
        } else {
            Toggle(option.name,isOn:Binding(get:{(value as? NSNumber)?.boolValue ?? false},set:{store.edit(option,$0)}))
        }
    }
}
