import SwiftUI

/// Non-activating, click-through surfaces. The underlying application keeps its drag and focus.
@MainActor
final class GestureOverlay {
    private var panels = [NSPanel]()
    private var footprint: FootprintWindow?
    private var previewRect: CGRect?
    private var reticle: Reticle?
    private var marked: GestureDrop?

    private func surface<V: View>(_ index: Int, at frame: CGRect, content: V) {
        if index == panels.count {
            let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.ignoresMouseEvents = true
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hidesOnDeactivate = false
            panel.hasShadow = false
            panel.level = .popUpMenu
            panel.animationBehavior = .none
            panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
            panels.append(panel)
        }
        let panel = panels[index]
        panel.setFrame(frame, display: false)
        panel.contentView = NSHostingView(rootView: content.frame(width: frame.width, height: frame.height))
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func aim(at point: CGPoint, in screen: CGRect, selection: (ThrowDirection, GestureAction, Bool)?) {
        let view = Reticle(direction: selection?.0, action: selection?.1, long: selection?.2 == true)
        guard reticle != view else { return }
        reticle = view
        let x = min(screen.maxX - 220, max(screen.minX, point.x - 110))
        let y = min(screen.maxY - 150, max(screen.minY, point.y - 100))
        surface(0, at: CGRect(x: x, y: y, width: 220, height: 150), content: view)
    }

    func draw(drops: [GestureDrop], panel: CGRect?, selected: GestureDrop?, force: Bool = false) {
        guard force || selected != marked else { return }
        marked = selected
        var index = 0
        if let panel {
            let row = drops.filter { panel.contains($0.frame) }
            surface(index, at: panel, content: Palette(cells: row, frame: panel, marked: selected))
            index += 1
        }
        for item in drops where panel?.contains(item.frame) != true {
            surface(index, at: item.frame, content: Text(item.action.title)
                .font(.system(size: 13, weight: .semibold)).lineLimit(1).padding(.horizontal, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(item == selected ? Color.white : .primary)
                .background(item == selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.regularMaterial), in: Capsule()))
            index += 1
        }
        if let selected, let panel, panel.contains(selected.frame),
           let screen = NSScreen.screens.first(where: { $0.frame.intersects(panel) }) {
            let frame = screen.visibleFrame
            let width = min(frame.width, 260)
            let x = min(frame.maxX - width, max(frame.minX, selected.frame.midX - width / 2))
            let y = panel.maxY + 40 <= frame.maxY ? panel.maxY + 6 : panel.minY - 38
            surface(index, at: CGRect(x: x, y: y, width: width, height: 32), content:
                Text(selected.action.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 6).background(.regularMaterial, in: Capsule()))
            index += 1
        }
        for unused in panels.dropFirst(index) { unused.orderOut(nil) }
    }

    func show(_ rect: CGRect?) {
        guard previewRect != rect else { return }
        previewRect = rect
        guard let rect, rect.isValidWindowFrame else {
            footprint?.orderOut(nil)
            return
        }
        if Defaults.hapticFeedbackOnSnap.userEnabled {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        if footprint == nil { footprint = FootprintWindow(initialFrame: rect) }
        footprint?.showPreview(in: rect, from: nil, duration: 0.1)
    }

    func hide() {
        reticle = nil
        marked = nil
        show(nil)
        for panel in panels where panel.isVisible { panel.orderOut(nil) }
    }
}

private struct Reticle: View, Equatable {
    let direction: ThrowDirection?
    let action: GestureAction?
    let long: Bool

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().fill(.regularMaterial)
                Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                ForEach(ThrowDirection.allCases, id: \.self) { sector in
                    let angle = Double(sector.rawValue) * Double.pi / 4
                    let active = direction == sector
                    Text(sector.arrow).font(.system(size: 17, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .foregroundStyle(active ? Color.white : .primary)
                        .background(active ? Color.accentColor : .clear, in: Circle())
                        .offset(x: cos(angle) * 34, y: -sin(angle) * 34)
                }
            }.frame(width: 100, height: 100)
            Text((long ? paneText("Far · ", "Дальше · ") : "") + (action?.title ?? ""))
                .font(.system(size: 13, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .opacity(action == nil ? 0 : 1)
        }
    }
}

private struct Palette: View {
    let cells: [GestureDrop]
    let frame: CGRect
    let marked: GestureDrop?

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 16).fill(.regularMaterial)
            ForEach(cells.indices, id: \.self) { index in
                let cell = cells[index]
                let active = cell == marked
                Group {
                    switch cell.action {
                    case .window(let action):
                        Image(nsImage: action.image).renderingMode(.template).resizable()
                            .scaledToFit().frame(width: 26, height: 24)
                    case .layout: Image(systemName: "square.grid.2x2")
                    case .command: Image(systemName: cell.action.paneCommand?.symbol ?? "rectangle.dashed")
                    case .custom:
                        Text(String(cell.action.title.prefix(3))).font(.system(.body, design: .rounded, weight: .semibold))
                    case .disabled: EmptyView()
                    }
                }
                .foregroundStyle(active ? Color.white : .primary)
                .frame(width: cell.frame.width - 4, height: cell.frame.height - 4)
                .background(active ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 10))
                .position(x: cell.frame.midX - frame.minX, y: frame.maxY - cell.frame.midY)
            }
        }
    }
}
