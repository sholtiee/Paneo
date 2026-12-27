import SwiftUI

struct WallpaperAdjustment: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    init(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double = 0.01) {
        self.title = title
        _value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        LabeledContent(title) {
            Slider(value: $value, in: range, step: step) { Text(title) }
                .labelsHidden().frame(minWidth: 48, maxWidth: 150)
            TextField(title, value: $value, format: .number.precision(.fractionLength(0...5)))
                .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit().frame(width: 64)
                .onChange(of: value) { _, n in
                    if !range.contains(n) { value = min(range.upperBound, max(range.lowerBound, n)) }
                }
        }
    }
}

struct SceneControls: View {
    let manifest: SceneManifest
    @Binding var settings: WallpaperSettings

    var body: some View {
        Section {
            if !manifest.subtitle.isEmpty { Text(manifest.subtitle).foregroundStyle(.secondary) }
            ForEach(manifest.parameters) { parameter in control(parameter) }
            if !manifest.parameters.contains(where: { $0.id == "cursor" && $0.type == .boolean }) {
                Toggle(paneText("React to pointer", "Реагировать на курсор"), isOn: $settings.cursor)
            }
            if !manifest.parameters.isEmpty {
                Button(paneText("Reset scene parameters", "Сбросить параметры сцены")) { settings.parameters = [:] }
            }
        } header: {
            Text(paneText("Scene", "Сцена"))
        }
    }

    @ViewBuilder private func control(_ parameter: SceneParameter) -> some View {
        let id = parameter.id
        let current = settings.parameters[id].flatMap { parameter.accepts($0) ? $0 : nil } ?? parameter.default
        switch current {
        case .number(let n):
            if let lower = parameter.min, let upper = parameter.max, let step = parameter.step {
                WallpaperAdjustment(parameter.title, Binding(get: { n }, set: {
                    settings.parameters[id] = .number(min(upper, max(lower, $0)))
                }), lower...upper, step)
            }
        case .boolean(let flag):
            Toggle(parameter.title, isOn: Binding(get: { flag }, set: { settings.parameters[id] = .boolean($0) }))
        case .color(let hex):
            let rgb = UInt32(hex.dropFirst(), radix: 16) ?? 0
            let current = Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                                blue: Double(rgb & 255) / 255)
            ColorPicker(parameter.title, selection: Binding(get: { current }, set: { color in
                guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return }
                let bytes = [converted.redComponent, converted.greenComponent, converted.blueComponent]
                    .map { Int((min(1, max(0, $0)) * 255).rounded()) }
                settings.parameters[id] = .color(String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2]))
            }), supportsOpacity: false)
        }
    }
}

struct WallpaperControls: View {
    let kind: WallpaperKind
    @Binding var settings: WallpaperSettings
    @Binding var policy: WallpaperPolicy

    var body: some View {
        Section {
            if kind != .scene {
                Picker(paneText("Scaling", "Масштаб"), selection: $settings.fit) {
                    ForEach(WallpaperFit.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if settings.fit != .stretch {
                    DisclosureGroup(paneText("Position in frame","Положение в кадре")) {
                        WallpaperAdjustment(paneText("Horizontal","По горизонтали"),
                            Binding(get: { settings.alignmentX ?? 0.5 }, set: { settings.alignmentX = $0 }), 0...1)
                        WallpaperAdjustment(paneText("Vertical","По вертикали"),
                            Binding(get: { settings.alignmentY ?? 0.5 }, set: { settings.alignmentY = $0 }), 0...1)
                        Button(paneText("Center image","По центру")) { settings.alignmentX = nil; settings.alignmentY = nil }
                    }
                }
            }
            WallpaperAdjustment(paneText("Speed", "Скорость"), $settings.speed, 0.25...4, 0.05)
            if kind != .scene {
                Toggle(paneText("Loop", "Зациклить"), isOn: $settings.loop)
                DisclosureGroup(paneText("Trim", "Фрагмент")) {
                    TextField(paneText("Start, seconds", "Начало, с"), value: $settings.start, format: .number)
                    TextField(paneText("End, seconds (0 = full)", "Конец, с (0 — до конца)"), value: $settings.end, format: .number)
                }
            }
            if kind == .video {
                WallpaperAdjustment(paneText("Volume", "Громкость"), $settings.volume, 0...1)
                if #available(macOS 14.2, *) {
                    Toggle(paneText("Mute while other audio plays", "Приглушать при звуке из других приложений"), isOn: $settings.duckAudio)
                }
            }
        } header: { Text(paneText("Playback", "Воспроизведение")) }

        Section {
            DisclosureGroup(paneText("Picture", "Изображение")) {
                WallpaperAdjustment(paneText("Brightness", "Яркость"), $settings.brightness, -1...1)
                WallpaperAdjustment(paneText("Contrast", "Контраст"), $settings.contrast, 0...2)
                WallpaperAdjustment(paneText("Saturation", "Насыщенность"), $settings.saturation, 0...2)
                WallpaperAdjustment(paneText("Dimming", "Затемнение"), $settings.dim, 0...1)
                WallpaperAdjustment(paneText("Blur", "Размытие"), $settings.blur, 0...40, 0.5)
            }
            DisclosureGroup(paneText("Quality", "Качество")) {
                Picker(paneText("Frame rate", "Частота кадров"), selection: $settings.fps) {
                    ForEach(WallpaperSettings.rates, id: \.self) { n in
                        Text(n == 0 ? paneText("Auto", "Авто") : "\(n) fps").tag(n)
                    }
                }
                Picker(paneText("Resolution", "Разрешение"), selection: $settings.resolution) {
                    ForEach(WallpaperSettings.resolutions, id: \.self) { n in
                        Text(n == 0 ? paneText("Auto", "Авто") : "\(n)p").tag(n)
                    }
                }
            }
            Button(paneText("Reset adjustments", "Сбросить настройки обоев")) { settings = WallpaperSettings() }
        }

        Section {
            DisclosureGroup(paneText("Auto-pause all wallpapers", "Автопауза всех обоев")) {
                Toggle(paneText("Full-screen apps", "Полноэкранные приложения"), isOn: $policy.pauseFullscreen)
                Toggle(paneText("On battery power", "Питание от аккумулятора"), isOn: $policy.pauseBattery)
                Toggle(paneText("Low Power Mode", "Энергосбережение"), isOn: $policy.pauseLowPower)
                Text(paneText("Playback always pauses when your Mac sleeps or locks.",
                              "Воспроизведение всегда приостанавливается в режиме сна и при блокировке."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
