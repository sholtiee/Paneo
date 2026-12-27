import SwiftUI

@MainActor
struct ExtraActionsView: View {
    @ObservedObject private var stash = PaneStash.shared
    private let recorder = ShortcutRecordingObserver()

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $stash.preferences.enabled) {
                    Label(paneText("Stash windows at screen edges", "Прятать окна у краёв экрана"),
                          systemImage: "rectangle.leadinghalf.inset.filled")
                }
                .toggleStyle(.switch)
                if stash.preferences.enabled {
                    Picker(paneText("Stash all windows", "Куда прятать все окна"), selection: $stash.preferences.bulkEdge) {
                        Text(paneText("Nearest edge", "К ближайшему краю")).tag("nearest")
                        Text(paneText("Left", "Влево")).tag("left")
                        Text(paneText("Right", "Вправо")).tag("right")
                        Text(paneText("Up", "Вверх")).tag("up")
                        Text(paneText("Down", "Вниз")).tag("down")
                    }
                }
            } footer: {
                Text(paneText("Use a Stash command in Paneo Map to hide a window. Move the pointer to its edge to reveal it. Click its tab to toggle it, or right-click to return it.",
                              "Спрячьте окно командой на карте Paneo. Подведите указатель к краю экрана, чтобы увидеть его. Нажмите на вкладку, чтобы показать или скрыть окно, или верните его правой кнопкой мыши."))
            }
            if !stash.items.isEmpty { windowList }
            if stash.preferences.enabled {
                tabSettings
                hoverSettings
                behaviorSettings
            }
            movement
        }
        .formStyle(.grouped)
    }

    private var windowList: some View {
        Section {
            ForEach(stash.items) { item in
                HStack(spacing: 8) {
                    if let image = item.app.icon {
                        Image(nsImage: image).resizable().frame(width: 20, height: 20)
                    }
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(paneText("Show", "Показать")) { stash.show(item) }
                    Button(paneText("Return", "Вернуть")) { stash.remove([item]) }
                }
            }
            Button(paneText("Return all windows", "Вернуть все окна")) { stash.restoreAll() }
        } header: {
            Text(paneText("Stashed windows", "Спрятанные окна"))
        }
    }

    private var tabSettings: some View {
        Section(paneText("Edge tabs", "Вкладки на краях экрана")) {
            Toggle(paneText("Show colored tabs", "Цветные вкладки"), isOn: $stash.preferences.tabs)
            if stash.preferences.tabs {
                Toggle(paneText("Use random colors", "Случайные цвета"), isOn: $stash.preferences.randomColor)
                Toggle(paneText("Show app icons", "Значки приложений"), isOn: $stash.preferences.showIcon)
                if stash.preferences.showIcon {
                    Stepper(value: $stash.preferences.iconSize, in: 12...32, step: 2) {
                        Text(paneText("Icon size", "Размер значка") + ": \(stash.preferences.iconSize) pt")
                    }
                }
                Toggle(paneText("Leave room for tabs", "Оставлять место для вкладок"), isOn: $stash.preferences.reserveSpace)
            }
        }
    }

    private var hoverSettings: some View {
        Section(paneText("Show and hide", "Показ и скрытие")) {
            delay(paneText("Show after", "Показать через"), value: $stash.preferences.showDelay)
            Toggle(paneText("Show only while holding ⌘", "Показывать только при нажатой ⌘"),
                   isOn: $stash.preferences.showCommand)
            Picker(paneText("Hide when the pointer", "Спрятать, когда указатель"), selection: $stash.preferences.hideOnLeave) {
                Text(paneText("Leaves the window", "Покидает окно")).tag(true)
                Text(paneText("Returns to the edge", "Возвращается к краю")).tag(false)
            }
            delay(paneText("Hide after", "Спрятать через"), value: $stash.preferences.hideDelay)
            Toggle(paneText("Hide only while holding ⌘", "Прятать только при нажатой ⌘"),
                   isOn: $stash.preferences.hideCommand)
            Stepper(value: $stash.preferences.sliver, in: 0...64) {
                Text(paneText("Visible strip", "Видимый край окна") + ": \(stash.preferences.sliver) pt")
            }
        }
    }

    private func delay(_ title: String, value: Binding<Double>) -> some View {
        LabeledContent(title) {
            Slider(value: value, in: 0...1, step: 0.1).frame(maxWidth: 140)
            Text(value.wrappedValue < 0.05 ? paneText("Instant", "Сразу")
                 : String(format: "%.1f", value.wrappedValue) + paneText(" s", " с"))
                .monospacedDigit().frame(width: 52, alignment: .trailing)
        }
    }

    private var behaviorSettings: some View {
        Section(paneText("Window behavior", "Поведение окон")) {
            Toggle(paneText("Show when the app becomes active", "Показывать при переходе в приложение"),
                   isOn: $stash.preferences.revealOnActivate)
            Toggle(paneText("Unstash when moved away from the edge", "Вернуть при перемещении от края"),
                   isOn: $stash.preferences.releaseMoved)
            Toggle(paneText("Unstash when another action runs", "Вернуть при выполнении другой команды"),
                   isOn: $stash.preferences.releaseOnAction)
            Toggle(paneText("Animate movement", "Анимировать перемещение"), isOn: $stash.preferences.animate)
            Toggle(paneText("Use a corner if the edge is blocked", "Прятать в угол, если край недоступен"),
                   isOn: $stash.preferences.fallback)
        }
    }

    private var movement: some View {
        Section {
            Stepper(value: $stash.preferences.nudge, in: 1...200) {
                Text(paneText("Nudge distance", "Шаг сдвига") + ": \(stash.preferences.nudge) pt")
            }
            systemShortcut(paneText("Previous Space", "Предыдущий рабочий стол"), key: PaneSpaceTransfer.previousKey)
            systemShortcut(paneText("Next Space", "Следующий рабочий стол"), key: PaneSpaceTransfer.nextKey)
        } header: {
            Text(paneText("Movement", "Перемещение"))
        } footer: {
            Text(paneText("Match the shortcuts in System Settings → Keyboard → Keyboard Shortcuts → Mission Control. Leave blank for ⌃← and ⌃→.",
                          "Укажите сочетания из «Системные настройки» → «Клавиатура» → «Сочетания клавиш» → Mission Control. По умолчанию: ⌃← и ⌃→."))
        }
    }

    private func systemShortcut(_ title: String, key: String) -> some View {
        LabeledContent(title) {
            MASShortcutViewRepresentable(defaultsKey: key, validator: PassthroughShortcutValidator(),
                                         recordingObserver: recorder).frame(width: 128, height: 20)
        }
    }
}
