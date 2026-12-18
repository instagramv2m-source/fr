import Foundation
import SwiftUI

/// Registry of app-owned controls the virtual cursor can "click".
/// iOS cannot inject touches, so SwiftUI controls register themselves
/// here (frame in global/scene coordinates + action); a virtual click
/// hit-tests this registry first, then falls back to window content.
@MainActor
public final class VirtualTargetRegistry: ObservableObject {
    public static let shared = VirtualTargetRegistry()

    struct Entry {
        var frame: CGRect
        var priority: Int
        var action: () -> Void
    }

    private var entries: [String: Entry] = [:]

    func register(id: String, frame: CGRect, priority: Int = 0, action: @escaping () -> Void) {
        entries[id] = Entry(frame: frame, priority: priority, action: action)
    }

    func unregister(id: String) {
        entries[id] = nil
    }

    /// Most specific (smallest area, then highest priority) target at point.
    func hitAction(at point: CGPoint) -> (() -> Void)? {
        var best: (entry: Entry, area: CGFloat)?
        for entry in entries.values where entry.frame.contains(point) {
            let area = entry.frame.width * entry.frame.height
            if let current = best {
                if area < current.area || (area == current.area && entry.priority > current.entry.priority) {
                    best = (entry, area)
                }
            } else {
                best = (entry, area)
            }
        }
        return best?.entry.action
    }
}

private struct VirtualTargetModifier: ViewModifier {
    let id: String
    let priority: Int
    let action: () -> Void
    @State private var frame: CGRect = .zero

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear {
                            frame = proxy.frame(in: .global)
                            VirtualTargetRegistry.shared.register(id: id, frame: frame, priority: priority, action: action)
                        }
                        .onChange(of: proxy.frame(in: .global)) { _, newFrame in
                            frame = newFrame
                            VirtualTargetRegistry.shared.register(id: id, frame: newFrame, priority: priority, action: action)
                        }
                }
            )
            .onDisappear { VirtualTargetRegistry.shared.unregister(id: id) }
    }
}

extension View {
    /// Registers this view as a virtual-cursor click target.
    func virtualTarget(id: String, priority: Int = 0, action: @escaping () -> Void) -> some View {
        modifier(VirtualTargetModifier(id: id, priority: priority, action: action))
    }
}
