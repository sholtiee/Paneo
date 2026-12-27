import SwiftUI
import AppKit

enum DisplayMapGeometry {
    static func project(_ rect: CGRect, from canvas: CGRect, into size: CGSize, padding: CGFloat) -> CGRect {
        guard DeskGeometry.usable(canvas), DeskGeometry.usable(rect) else { return .zero }
        let factor = max(0, min((size.width - 2*padding) / canvas.width, (size.height - 2*padding) / canvas.height))
        return CGRect(x: (rect.minX - canvas.midX)*factor + size.width/2,
                      y: (rect.minY - canvas.midY)*factor + size.height/2,
                      width: rect.width*factor, height: rect.height*factor)
    }
}

struct PaneDesktop: View {
    let displays: [NSScreen]
    let windows: [WindowInfo]
    let selected: Int
    var target: CGWindowID?
    var preview: CGRect?
    var onDisplay: (Int) -> Void
    var onWindow: ((WindowInfo) -> Void)?
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        let bounds = displays.map { $0.frame.screenFlipped }.reduce(CGRect.null) { $0.union($1) }
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                ForEach(displays.indices, id:\.self) { i in
                    let display = displays[i]
                    let box = DisplayMapGeometry.project(display.frame.screenFlipped, from:bounds, into:size, padding:14)
                    let radius = max(4, min(box.height,box.width)*0.065)
                    let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
                    Button { onDisplay(i) } label: {
                        ZStack {
                            shape.fill(LinearGradient(colors: scheme == .dark ?
                                [Color(red:0.11,green:0.20,blue:0.34),Color(red:0.13,green:0.38,blue:0.54)] :
                                [Color(red:0.79,green:0.88,blue:1),Color(red:0.54,green:0.75,blue:0.93)],
                                startPoint:.topLeading,endPoint:.bottomTrailing))
                            if windows.isEmpty {
                                Image(systemName: "display").font(.title2).foregroundStyle(.secondary)
                            }
                            shape.strokeBorder(i == selected ? Color.accentColor : Color.secondary.opacity(0.35), lineWidth:i == selected ? 2 : 1)
                        }.frame(width:box.width,height:box.height).contentShape(shape)
                    }.buttonStyle(.plain)
                    .help(display.localizedName).accessibilityLabel(display.localizedName)
                    .position(x:box.midX,y:box.midY)
                }
                ForEach(Array(windows.prefix(40).reversed()),id:\.id) { w in
                    let box = DisplayMapGeometry.project(w.frame.intersection(bounds),from:bounds,into:size,padding:14)
                    let current = w.id == target
                    if box.width >= 7 && box.height >= 7 {
                        Button { onWindow?(w) } label: {
                            RoundedRectangle(cornerRadius:min(7,box.height/6))
                                .fill(Color(nsColor:.windowBackgroundColor).opacity(current ? 0.88:0.47))
                                .overlay {
                                    RoundedRectangle(cornerRadius:min(7,box.height/6))
                                        .stroke(current ? Color.accentColor : Color.black.opacity(0.15),
                                                style:StrokeStyle(lineWidth: current ? 2:0.7,dash:current && preview != nil ? [4,3]:[]))
                                }
                                .overlay {
                                    if min(box.width,box.height)>21, let icon = NSRunningApplication(processIdentifier:w.pid)?.icon {
                                        Image(nsImage:icon).resizable().frame(width:20,height:20)
                                    }
                                }
                                .frame(width:box.width,height:box.height).shadow(color:.black.opacity(0.08),radius:3,y:2)
                        }.buttonStyle(.plain).position(x:box.midX,y:box.midY)
                        .accessibilityLabel(w.processName ?? String(localized: "Window")).help(w.processName ?? String(localized: "Window"))
                        .allowsHitTesting(onWindow != nil).accessibilityHidden(onWindow == nil)
                    }
                }
                if let preview, DeskGeometry.usable(preview) {
                    let box = DisplayMapGeometry.project(preview,from:bounds,into:size,padding:14)
                    RoundedRectangle(cornerRadius:7).fill(Color.accentColor.opacity(0.28))
                        .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(Color.accentColor,lineWidth:2))
                        .frame(width:box.width,height:box.height).position(x:box.midX,y:box.midY)
                        .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:box)
                        .allowsHitTesting(false)
                }
            }.frame(width:size.width,height:size.height)
        }
    }

    static func catalog() -> [WindowInfo] {
        let applications = Set(NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid() && !$0.isHidden
        }.map(\.processIdentifier))
        return WindowUtil.getWindowList(forceRefresh:true).filter {
            applications.contains($0.pid) && $0.level == 0 && $0.alpha > 0 && $0.frame.width > 40 && $0.frame.height > 28
        }
    }
}

@MainActor
final class MapState: ObservableObject {
    @Published var text = "" { didSet { index = 0; refresh() } }
    @Published var index = 0
    @Published var screenIndex = 0
    @Published var preview: CGRect?
    @Published var target: AccessibilityElement?
    @Published var targetID: CGWindowID?
    @Published var source = ""
    let displays = NSScreen.screens
    let windows = PaneDesktop.catalog()
    let catalog = PaneCommands.shared.all.filter { $0.id != PaneCommands.mapID }
    let overlay: NSPanel
    var screen: NSScreen? { displays.indices.contains(screenIndex) ? displays[screenIndex] : nil }
    var results: [PaneCommand] {
        if text.isEmpty {
            let ids = ["left-half","right-half","maximize","center","first-two-thirds","last-third","tile-all","undo","redo","save-layout"]
            let list = ids.compactMap { id in catalog.first { $0.id == id } }
            return list + catalog.filter { !ids.contains($0.id) }
        }
        let commands = catalog.filter { $0.matches(text) }
        let apps = windows.filter { $0.processName?.localizedCaseInsensitiveContains(text) == true }
            .map { PaneCommand(id:"window:\($0.id)",title: $0.processName ?? "",symbol:"macwindow") }
        return commands + apps
    }
    var selected: PaneCommand? { results.indices.contains(index) ? results[index] : nil }
    init(target: AccessibilityElement?) {
        self.target = target
        self.overlay = NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        overlay.level = .floating
        overlay.ignoresMouseEvents = true
        overlay.backgroundColor = .clear
        overlay.isOpaque = false
        overlay.hasShadow = false
        overlay.isReleasedWhenClosed = false
        overlay.contentView = NSHostingView(rootView: RoundedRectangle(cornerRadius:16,style:.continuous)
            .fill(Color.accentColor.opacity(0.12)).overlay(RoundedRectangle(cornerRadius:16,style:.continuous).strokeBorder(Color.accentColor,lineWidth:3)).padding(4))
        choose(target)
    }
    func choose(_ window: AccessibilityElement?) {
        target = window
        targetID = window?.windowId
        source = window?.pid.flatMap { NSRunningApplication(processIdentifier:$0)?.localizedName } ?? paneText("No focused window","Нет активного окна")
        if let frame = window?.frame, let s = ScreenDetection().screenContaining(frame,screens:displays) {
            screenIndex = displays.firstIndex(of:s) ?? 0
        }
        refresh()
    }
    func select(_ info: WindowInfo) {
        guard let w = AccessibilityElement.getWindowElement(info.id), w.pid == info.pid else { NSSound.beep();return }
        choose(w)
        text = ""
    }
    func move(_ step: Int) {
        guard !results.isEmpty else { return }
        index = (index + step + results.count) % results.count
        refresh()
    }
    func advanceDisplay(_ step:Int) {
        guard !displays.isEmpty else { return }
        screenIndex = (screenIndex + step + displays.count) % displays.count
        refresh()
    }
    func refresh() {
        var next: CGRect?
        if let w = target, let s = screen, let item = selected, let action = item.action,
           let calc = WindowCalculationFactory.calculationsByAction[action], let usable = (action.classification == .display ? ScreenDetection().detectScreens(using:w) : ScreenDetection().detectScreens(at:s)) {
            let frame = w.logicalFrame
            let id = w.windowId
            let last = id.flatMap { AppDelegate.windowHistory.lastRectangleActions[$0] }
            if DeskGeometry.usable(frame), var result = calc.preview(.init(window:Window(id:id,rect:frame.screenFlipped),usableScreens:action.classification == .display ? usable : UsableScreens(currentScreen:s,numScreens:1),action:action,lastAction:last,ignoreTodo:false)) {
                GapTargetAdjuster().adjust(&result,action:action,windowId:id)
                next = result.rect.screenFlipped
            }
        }
        if let item = selected, item.id.hasPrefix("custom:"), let target, let screen {
            next = WorkspaceStore.shared.previewCustom(named:String(item.id.dropFirst(7)), window:target, screen:screen)
        }
        preview = next.flatMap { DeskGeometry.usable($0) ? $0 : nil }
        if let next, DeskGeometry.usable(next) {
            overlay.setFrame(next.screenFlipped,display:true)
            overlay.orderFrontRegardless()
        } else { overlay.orderOut(nil) }
    }
    func apply() {
        guard let item = selected else { NSSound.beep();return }
        if item.id.hasPrefix("window:"), let info = windows.first(where: { "window:\($0.id)" == item.id }) { select(info);return }
        guard let s = screen, NSScreen.screens.contains(s) else { MapPanel.shared.dismiss();return }
        if let target, target.windowId != targetID || target.isWindow != true { NSSound.beep();MapPanel.shared.dismiss();return }
        MapPanel.shared.dismiss()
        PaneCommands.shared.run(item,on:target,screen:s)
    }
}

struct PaneMapView: View {
    @ObservedObject var model: MapState
    @FocusState private var searching: Bool
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField(paneText("Search commands, layouts and apps","Команды, раскладки и приложения"),text:$model.text)
                    .textFieldStyle(.plain).font(.title3).focused($searching).onSubmit { model.apply() }
                Button { MapPanel.shared.dismiss() } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help(paneText("Close","Закрыть"))
            }.padding(16)
            Divider()
            PaneDesktop(displays:model.displays,windows:model.windows,selected:model.screenIndex,target:model.targetID,preview:model.preview,
                        onDisplay:{ model.screenIndex = $0;model.refresh() },onWindow:model.select).frame(height:194)
            HStack {
                Text(model.source).fontWeight(.medium)
                Text("·  " + (model.screen?.localizedName ?? "")).foregroundStyle(.secondary)
                Spacer()
                if let p = model.preview { Text("\(Int(p.width)) × \(Int(p.height))").monospacedDigit() }
            }.font(.callout).padding(.horizontal,18).padding(.bottom,12)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing:2) {
                        ForEach(Array(model.results.enumerated()),id:\.element.id) { i,item in
                            Button {
                                model.index = i
                                model.apply()
                            } label: {
                                HStack(spacing:12) {
                                    if let a = item.action { Image(nsImage:a.image).resizable().scaledToFit().frame(width:21,height:16) }
                                    else { Image(systemName:item.symbol).frame(width:21) }
                                    Text(item.title).lineLimit(1)
                                    Spacer()
                                    if let shortcut = ShortcutCycle.shortcut(forDefaultsKey:item.key) {
                                        Text(shortcut.description).font(.callout).foregroundStyle(.secondary)
                                    }
                                    if model.index == i { Image(systemName:"return").foregroundStyle(.secondary) }
                                }.padding(.horizontal,10).frame(height:31).contentShape(Rectangle())
                                    .background(model.index == i ? Color.accentColor.opacity(0.16):.clear,in:RoundedRectangle(cornerRadius:7))
                            }.buttonStyle(.plain).id(i)
                             .onHover { inside in if inside && i != model.index {model.index = i;model.refresh()} }
                        }
                        if model.results.isEmpty { ContentUnavailableView.search(text:model.text) }
                    }.padding(8)
                }.onChange(of:model.index) { _, i in reader.scrollTo(i) }
            }.frame(height:190)
            Divider()
            HStack {
                Text(paneText("↑↓  Select    ⇧← →  Display","↑↓  Выбор    ⇧← →  Дисплей"))
                Spacer()
                Text(paneText("↩  Apply     esc  Cancel","↩  Применить     esc  Отмена"))
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,16).padding(.vertical,10)
        }.frame(width:530).background(.regularMaterial,in:RoundedRectangle(cornerRadius:20,style:.continuous))
         .onAppear { searching = true }
    }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class MapPanel: NSObject, NSWindowDelegate {
    static let shared = MapPanel()
    private var panel: NSPanel?
    private var model: MapState?
    private var keys: Any?
    func show() {
        if panel != nil { dismiss();return }
        guard AXIsProcessTrusted(), PaneCommands.shared.running else { AppDelegate.instance.openPreferences(self);return }
        let focused = AccessibilityElement.getFocusedWindowElement()
        let target = focused?.pid == getpid() ? nil : focused
        let m = MapState(target:target)
        let view = NSHostingView(rootView:PaneMapView(model:m))
        let p = KeyPanel(contentRect:CGRect(origin:.zero,size:view.fittingSize),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.level = .popUpMenu
        p.delegate = self
        p.backgroundColor = .clear
        p.isOpaque = false
        p.isReleasedWhenClosed = false
        p.isMovableByWindowBackground = true
        p.contentView = view
        p.center()
        self.panel = p
        model = m
        keys = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] e in
            guard let self, e.window === self.panel else { return e }
            switch e.keyCode {
            case 53: self.dismiss()
            case 125: m.move(1)
            case 126: m.move(-1)
            case 123 where e.modifierFlags.contains(.shift), 124 where e.modifierFlags.contains(.shift): m.advanceDisplay(e.keyCode == 123 ? -1 : 1)
            case 36,76: m.apply()
            default: return e
            }
            return nil
        }
        p.makeKeyAndOrderFront(nil)
    }
    func dismiss() {
        if let keys { NSEvent.removeMonitor(keys);self.keys = nil }
        model?.overlay.orderOut(nil)
        model = nil
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
    }
    func windowDidResignKey(_ notification:Notification) { dismiss() }
}
