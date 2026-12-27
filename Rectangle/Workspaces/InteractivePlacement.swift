import SwiftUI

extension WorkspaceEntry {
    // An alternate copies the first step, including its UUID. Select it by the
    // alternate's ID so editing the copy cannot change the original position.
    subscript(editorStep id: UUID?) -> WorkspaceStep {
        get {
            alternates.first { $0.id == id }?.step ?? steps.first { $0.id == id } ?? steps[0]
        }
        set {
            if let i = alternates.firstIndex(where: { $0.id == id }) {
                alternates[i].step = newValue
            } else if let i = steps.firstIndex(where: { $0.id == (id ?? steps[0].id) }) {
                steps[i] = newValue
            }
        }
    }
}

/// Use the same display coordinates and rounding as applying the layout.
struct InteractivePlacement {
    let display: WorkspaceDisplay
    let scale: CGFloat

    enum Grip: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        var left: Bool { self == .topLeft || self == .bottomLeft }
        var top: Bool { self == .topLeft || self == .topRight }
    }

    init(display: WorkspaceDisplay, size: CGSize) {
        self.display = display
        scale = min(max(1, size.width) / display.frame.width, max(1, size.height) / display.frame.height)
    }

    private func frame(_ step: WorkspaceStep) -> CGRect {
        let bounds = display.frame
        return step.frame(current: bounds.insetBy(dx: bounds.width / 6, dy: bounds.height / 6), in: bounds)
    }

    func preview(_ step: WorkspaceStep) -> CGRect {
        let rect = frame(step)
        return CGRect(x: (rect.minX - display.frame.minX) * scale, y: (rect.minY - display.frame.minY) * scale,
                      width: rect.width * scale, height: rect.height * scale)
    }

    func adjusting(_ step: WorkspaceStep, translation: CGSize, grip: Grip? = nil) -> WorkspaceStep {
        guard step.kind == .place else { return step }
        let bounds = display.frame
        let rect = frame(step)
        let dx = translation.width / scale, dy = translation.height / scale
        var target = rect
        if let grip {
            // Keep the opposite corner fixed, even when the pointer crosses it.
            let minWidth = min(rect.width, 16 / scale), minHeight = min(rect.height, 16 / scale)
            let left = grip.left ? max(bounds.minX, min(rect.minX + dx, rect.maxX - minWidth)) : rect.minX
            let top = grip.top ? max(bounds.minY, min(rect.minY + dy, rect.maxY - minHeight)) : rect.minY
            let right = grip.left ? rect.maxX : min(bounds.maxX, max(rect.maxX + dx, rect.minX + minWidth))
            let bottom = grip.top ? rect.maxY : min(bounds.maxY, max(rect.maxY + dy, rect.minY + minHeight))
            target = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        } else {
            target.origin.x = max(bounds.minX, min(rect.minX + dx, bounds.maxX - rect.width))
            target.origin.y = max(bounds.minY, min(rect.minY + dy, bounds.maxY - rect.height))
        }
        guard target != rect else { return step }
        var result = WorkspaceStep.capture(frame: target, display: display, relative: true)
        result.id = step.id
        result.destination = step.destination
        result.displayName = step.displayName
        return result
    }
}

struct WorkspacePlacementView: View {
    @Binding var step: WorkspaceStep
    let display: WorkspaceDisplay
    let neighbors: [WorkspaceStep]
    @GestureState private var start: WorkspaceStep?

    var body: some View {
        VStack(spacing: 7) {
            GeometryReader { proxy in
                let placement = InteractivePlacement(display: display, size: proxy.size)
                let box = placement.preview(step)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(.secondary.opacity(0.06))
                        .strokeBorder(.secondary.opacity(0.45))
                    ForEach(neighbors.indices, id: \.self) { i in
                        let other = placement.preview(neighbors[i])
                        RoundedRectangle(cornerRadius: 3)
                            .fill(.secondary.opacity(0.12))
                            .strokeBorder(.secondary.opacity(0.5))
                            .frame(width: other.width, height: other.height)
                            .position(x: other.midX, y: other.midY)
                    }
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.accentColor.opacity(0.24))
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                        .overlay {
                            if box.width > 32 && box.height > 26 {
                                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .frame(width: box.width, height: box.height)
                        .contentShape(Rectangle())
                        .gesture(drag(placement))
                        .position(x: box.midX, y: box.midY)
                    ForEach(InteractivePlacement.Grip.allCases, id: \.self) { grip in
                        Circle()
                            .fill(Color(nsColor: .controlBackgroundColor))
                            .strokeBorder(Color.accentColor, lineWidth: 1.5)
                            .frame(width: 8, height: 8)
                            .padding(3).contentShape(Rectangle())
                            .gesture(drag(placement, grip: grip))
                            .position(x: grip.left ? box.minX : box.maxX, y: grip.top ? box.minY : box.maxY)
                    }
                }
                .frame(width: display.frame.width * placement.scale, height: display.frame.height * placement.scale)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
            .padding(6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(paneText("Layout preview", "Предпросмотр раскладки") + ": " + display.name)
            .accessibilityValue(step.summary)
            Text(paneText("Drag the window or its corners", "Тяните окно или его углы"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func drag(_ placement: InteractivePlacement, grip: InteractivePlacement.Grip? = nil) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .updating($start) { _, initial, _ in
                if initial == nil { initial = step }
            }
            .onChanged { value in
                step = placement.adjusting(start ?? step, translation: value.translation, grip: grip)
            }
    }
}
