import SwiftUI

/// Scroll-safe drag scrubbing modifier that guarantees `onCommit` fires even when a parent
/// vertical `ScrollView` cancels the gesture mid-drag (where `DragGesture.onEnded` never runs).
public struct NordicScrubGestureModifier: ViewModifier {
    let isEnabled: Bool
    let onChanged: (_ locationX: CGFloat, _ width: CGFloat) -> Void
    let onCommit: () -> Void

    @GestureState private var isDragging: Bool = false
    @State private var didTrackActiveDrag: Bool = false
    @State private var trackWidth: CGFloat = 0

    public init(
        isEnabled: Bool = true,
        onChanged: @escaping (_ locationX: CGFloat, _ width: CGFloat) -> Void,
        onCommit: @escaping () -> Void
    ) {
        self.isEnabled = isEnabled
        self.onChanged = onChanged
        self.onCommit = onCommit
    }

    public func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { trackWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { _, newWidth in
                            trackWidth = newWidth
                        }
                }
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDragging) { _, state, _ in
                        guard isEnabled else { return }
                        state = true
                    }
                    .onChanged { value in
                        guard isEnabled, trackWidth > 0 else { return }
                        didTrackActiveDrag = true
                        onChanged(value.location.x, trackWidth)
                    }
                    .onEnded { value in
                        guard isEnabled, trackWidth > 0 else { return }
                        onChanged(value.location.x, trackWidth)
                        didTrackActiveDrag = false
                        onCommit()
                    }
            )
            .onChange(of: isEnabled) { _, enabled in
                if !enabled {
                    didTrackActiveDrag = false
                }
            }
            .onChange(of: isDragging) { wasDragging, nowDragging in
                // If a parent ScrollView cancels the drag, `onEnded` is never called, but
                // `@GestureState` reliably resets from `true` to `false`.
                if isEnabled && wasDragging && !nowDragging && didTrackActiveDrag {
                    didTrackActiveDrag = false
                    onCommit()
                }
            }
    }
}

public extension View {
    func nordicScrubGesture(
        isEnabled: Bool = true,
        onChanged: @escaping (_ locationX: CGFloat, _ width: CGFloat) -> Void,
        onCommit: @escaping () -> Void
    ) -> some View {
        modifier(
            NordicScrubGestureModifier(
                isEnabled: isEnabled,
                onChanged: onChanged,
                onCommit: onCommit
            )
        )
    }
}
