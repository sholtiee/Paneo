import SwiftUI

@MainActor
struct GestureSettingsView: View {
    @ObservedObject private var gestures = PaneGestures.shared
    @ObservedObject private var workspaces = WorkspaceStore.shared

    private var profiles: [WorkspaceProfile] {
        workspaces.archive.profiles.filter { $0.kind == .custom || !$0.hideOthers }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var positions: [WorkspaceProfile] { profiles.filter { $0.kind == .custom } }

    var body: some View {
        Form {
            if gestures.options.hasConflict {
                Label(paneText("Two gestures share a trigger. Choose different keys or buttons.",
                               "У двух жестов одинаковая комбинация. Измените клавиши или кнопки."),
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if gestures.mouseConflict {
                Label(paneText("A mouse shortcut already uses this button combination. Its gesture is paused.",
                               "Комбинация кнопки уже назначена команде. Этот жест приостановлен."),
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            throwSettings
            Section {
                GestureTriggerEditor(title: paneText("Quick throw", "Быстрый бросок"),
                                     trigger: $gestures.options.quick, allowMouse: false)
                if gestures.options.quick.enabled {
                    DirectionSettings(title: paneText("Directions", "Направления"),
                                       actions: $gestures.options.quickActions, quick: true,
                                       profiles: profiles)
                }
            } footer: {
                Text(paneText("While moving across a window, tap the modifiers. Only four directions are used. No preview appears.",
                              "Двигайте курсор по окну и коротко нажмите клавиши. Работают четыре направления, без предпросмотра."))
            }
            motionSettings
            dragSettings
        }
        .formStyle(.grouped)
    }

    private var throwSettings: some View {
        Section {
            GestureTriggerEditor(title: paneText("Window throw", "Бросок окна"), trigger: $gestures.options.radial)
            GestureTriggerEditor(title: paneText("Two-finger scroll", "Прокрутка двумя пальцами"),
                                 trigger: $gestures.options.trackpad, allowMouse: false)
            if gestures.options.radial.enabled || gestures.options.trackpad.enabled {
                Toggle(paneText("Show direction guide", "Показывать направления"), isOn: $gestures.options.showReticle)
                Stepper(paneText("Safe radius: ", "Радиус покоя: ") + "\(Int(gestures.options.safeDistance)) pt",
                        value: $gestures.options.safeDistance, in: 6...96, step: 2)
                DirectionSettings(title: paneText("Directions", "Направления"),
                                   actions: $gestures.options.normalActions, profiles: profiles)
                Toggle(paneText("Long throw", "Дальний бросок"), isOn: $gestures.options.longEnabled)
                if gestures.options.longEnabled {
                    Stepper(paneText("Threshold: ", "Расстояние: ") + "\(Int(gestures.options.longDistance)) pt",
                            value: $gestures.options.longDistance, in: 110...800, step: 10)
                    DirectionSettings(title: paneText("Long throw directions", "Направления дальнего броска"),
                                       actions: $gestures.options.longActions, profiles: profiles)
                }
            }
        } header: {
            Text(paneText("Throw", "Бросок"))
        } footer: {
            Text(paneText("Point at a window, hold your keys or button, move, then release. On a trackpad, hold the chosen keys and scroll with two fingers. Return to the center or press Esc to cancel.",
                          "Наведите курсор на окно, удерживайте клавиши или кнопку, переместите курсор и отпустите. На трекпаде удерживайте клавиши и прокручивайте двумя пальцами. Для отмены вернитесь к центру или нажмите Esc."))
        }
    }

    private var motionSettings: some View {
        Section {
            GestureTriggerEditor(title: paneText("Move", "Перемещение"), trigger: $gestures.options.move)
            GestureTriggerEditor(title: paneText("Resize", "Изменение размера"), trigger: $gestures.options.resize)
            if gestures.options.resize.enabled {
                Toggle(paneText("Resize from nearest corner", "Менять размер от ближайшего угла"),
                       isOn: $gestures.options.nearestCorner)
                Toggle(paneText("Keep edges touching the display fixed", "Закреплять края, совпадающие с границами экрана"),
                       isOn: $gestures.options.keepPinnedEdges)
                Toggle(paneText("Resize centered windows symmetrically", "Симметрично менять размер окон по центру"),
                       isOn: $gestures.options.centeredResize)
            }
        } header: {
            Text(paneText("Window under the pointer", "Окно под курсором"))
        } footer: {
            Text(paneText("Hold the trigger and move the pointer anywhere inside a window. Press Esc to restore its original frame.",
                          "Удерживайте комбинацию и двигайте курсор в любой части окна. Esc возвращает исходное положение и размер."))
        }
    }

    private var dragSettings: some View {
        Section {
            Toggle(paneText("Snap panel", "Панель привязки"), isOn: $gestures.options.panelEnabled)
            if gestures.options.panelEnabled {
                Picker(paneText("Position", "Положение"), selection: $gestures.options.panelPlacement) {
                    ForEach(SnapPanelLocation.allCases, id: \.self) { position in Text(position.title).tag(position) }
                }
                panelItems
            }
            Toggle(paneText("Custom drop targets", "Пользовательские цели"), isOn: $gestures.options.targetsEnabled)
            if gestures.options.targetsEnabled {
                if positions.isEmpty {
                    Text(paneText("Save a custom size and position first.", "Сначала сохраните свой размер и положение окна."))
                        .foregroundStyle(.secondary)
                }
                ForEach(positions) { profile in
                    Toggle(profile.name, isOn: target(profile.id))
                }
            }
            if gestures.options.panelEnabled || gestures.options.targetsEnabled {
                ModifierPicker(title: paneText("Show while dragging", "Показывать при перетаскивании"),
                               value: $gestures.options.dragModifiers, allowNone: true)
                if gestures.options.dragModifiers != 0 {
                    Toggle(paneText("Show only when those keys are released", "Показывать, только если эти клавиши не нажаты"),
                           isOn: $gestures.options.invertDragModifiers)
                }
            }
        } header: {
            Text(paneText("Drag to snap", "Привязка при перетаскивании"))
        } footer: {
            Text(paneText("Drag a window by its title bar, then drop the pointer on a panel icon or a named target.",
                          "Перетащите окно за заголовок и отпустите кнопку над значком на панели или над именем цели."))
        }
    }

    private var panelItems: some View {
        DisclosureGroup(paneText("Panel actions", "Действия на панели")) {
            ForEach(gestures.options.panelActions.indices, id: \.self) { index in
                HStack {
                    GestureActionPicker(label: "\(index + 1)", action: $gestures.options.panelActions[index],
                                        profiles: profiles)
                    Button {
                        gestures.options.panelActions.remove(at: index)
                    } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .disabled(gestures.options.panelActions.count == 1)
                    .help(paneText("Remove", "Удалить"))
                }
            }
            Button(paneText("Add action", "Добавить действие")) {
                gestures.options.panelActions.append(.window(.center))
            }.disabled(gestures.options.panelActions.count >= 10)
        }
    }

    private func target(_ id: UUID) -> Binding<Bool> {
        Binding(get: { gestures.options.targets.contains(id) }, set: { selected in
            if selected { gestures.options.targets.append(id) }
            else { gestures.options.targets.removeAll { $0 == id } }
        })
    }
}

private struct GestureTriggerEditor: View {
    let title: String
    @Binding var trigger: GestureTrigger
    var allowMouse = true

    var body: some View {
        Toggle(title, isOn: $trigger.enabled)
        if trigger.enabled {
            ModifierPicker(title: paneText("Modifiers", "Клавиши"), value: $trigger.modifiers,
                           allowNone: allowMouse && trigger.button >= 3)
            if allowMouse {
                Picker(paneText("Mouse button", "Кнопка мыши"), selection: $trigger.button) {
                    Text(paneText("No click", "Без нажатия")).tag(0)
                    Text(paneText("Left", "Левая")).tag(1)
                    Text(paneText("Right", "Правая")).tag(2)
                    Text(paneText("Middle", "Средняя")).tag(3)
                    ForEach(4...16, id: \.self) { number in Text("\(number)").tag(number) }
                }
                .onChange(of: trigger.button) { _, _ in
                    if !trigger.isValid { trigger.modifiers = NSEvent.ModifierFlags.control.rawValue }
                }
            }
        }
    }
}

private struct ModifierPicker: View {
    let title: String
    @Binding var value: UInt
    let allowNone: Bool

    private static let choices: [(value: UInt, label: String)] = {
        let keys: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return (1..<16).map { mask in
            var value: UInt = 0, label = ""
            for (index, key) in keys.enumerated() where mask & (1 << index) != 0 {
                value |= key.0.rawValue
                label += key.1
            }
            return (value, label)
        }
    }()

    var body: some View {
        Picker(title, selection: $value) {
            if allowNone || value == 0 { Text(paneText("None", "Нет")).tag(UInt(0)) }
            ForEach(Self.choices, id: \.value) { item in Text(item.label).tag(item.value) }
        }
    }
}

private struct DirectionSettings: View {
    let title: String
    @Binding var actions: [GestureAction]
    var quick = false
    let profiles: [WorkspaceProfile]
    var body: some View {
        DisclosureGroup(title) {
            ForEach(actions.indices, id: \.self) { index in
                if let direction = ThrowDirection(rawValue: index * (quick ? 2 : 1)) {
                    GestureActionPicker(label: direction.arrow, action: $actions[index], profiles: profiles, quick: quick)
                }
            }
        }
    }
}

private struct GestureActionPicker: View {
    let label: String
    @Binding var action: GestureAction
    let profiles: [WorkspaceProfile]
    var quick = false

    var body: some View {
        HStack {
            Text(label).font(.system(size: 17, weight: .medium))
            Spacer()
            Menu {
                Button(paneText("None", "Нет")) { action = .disabled }
                let custom = profiles.filter { $0.kind == .custom }
                let layouts = profiles.filter { $0.kind == .layout }
                if !custom.isEmpty {
                    Menu(paneText("Custom", "Свои позиции")) {
                        ForEach(custom) { profile in Button(profile.name) { action = .custom(profile.id) } }
                    }
                }
                if !layouts.isEmpty {
                    Menu(paneText("Saved layouts", "Сохранённые раскладки")) {
                        ForEach(layouts) { profile in Button(profile.name) { action = .layout(profile.id) } }
                    }
                }
                ForEach(GestureCommandGroup.allCases, id: \.self) { group in
                    Menu(group.title) {
                        ForEach(group.ids, id: \.self) { id in
                            if let command = GestureCommandGroup.catalog[id] {
                                Button(command.title) { action = .command(id) }
                            }
                        }
                    }
                }
                if quick {
                    Menu(paneText("More actions", "Другие действия")) { actions(GestureAction.quickExtras) }
                }
                Divider()
                actions(GestureAction.placements.filter { $0.category == nil || $0.category == .size })
                ForEach([WindowActionCategory.thirds, .fourths, .sixths, .eighths, .twelfths, .sixteenths], id: \.self) { category in
                    Menu(category.displayName) {
                        actions(GestureAction.placements.filter { $0.category == category })
                    }
                }
            } label: { Text(action.title).lineLimit(1) }
            .frame(maxWidth: 250)
        }
    }

    private func actions(_ choices: [WindowAction]) -> some View {
        ForEach(choices, id: \.rawValue) { choice in
            Button(choice.displayName ?? choice.name) { action = .window(choice) }
        }
    }
}
