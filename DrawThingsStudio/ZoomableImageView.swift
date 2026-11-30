import SwiftUI
import AppKit

// MARK: - Pinch, pan and reset for a fitted image

/// Generate's view-mode gestures, shared with the Style Browser and Project
/// Browser large views: pinch zooms (0.5–6×), drag pans, double-click resets,
/// and a "%" pill appears once you've zoomed. The caller applies `scale` and
/// `offset` to whatever it draws (`.scaleEffect(scale).offset(offset)`), so
/// Generate can keep its own frame and share the values with its edit layers.
struct ZoomPanGestures: ViewModifier {
    @Binding var scale: CGFloat
    @Binding var offset: CGSize
    /// Pan only once zoomed in or out. The browsers set this so a plain drag on
    /// an unzoomed image is left to the image itself (the Style Browser's drag
    /// of the PNG out to Draw Things).
    var panRequiresZoom = false

    @State private var lastScale: CGFloat = 1.0
    @State private var lastOffset: CGSize = .zero
    @State private var dragActive = false
    @State private var pinchActive = false

    private var isZoomed: Bool { abs(scale - 1.0) > 0.01 }

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .gesture(panGesture, including: panRequiresZoom && !isZoomed ? .subviews : .all)
            .simultaneousGesture(pinchGesture)
            .simultaneousGesture(TapGesture(count: 2).onEnded { reset(animated: true) })
            .overlay(alignment: .bottomTrailing) {
                if isZoomed {
                    Button { reset(animated: true) } label: {
                        Text("\(Int(scale * 100))%")
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help("Reset zoom to 100% (drag pans, pinch zooms, double-click resets)")
                    .padding([.bottom, .trailing], 12)
                }
            }
    }

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { v in
                if !dragActive {
                    dragActive = true
                    lastOffset = offset
                }
                offset = CGSize(width: lastOffset.width + v.translation.width,
                                height: lastOffset.height + v.translation.height)
            }
            .onEnded { _ in
                dragActive = false
                lastOffset = offset
            }
    }

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if !pinchActive {
                    pinchActive = true
                    lastScale = scale
                }
                let scaled = lastScale * value
                guard scaled.isFinite else { return }
                scale = min(6.0, max(0.5, scaled))
            }
            .onEnded { _ in
                pinchActive = false
                if abs(scale - 1.0) < 0.05 {
                    reset(animated: true)
                }
                lastScale = scale
            }
    }

    private func reset(animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.15)) {
                scale = 1.0
                offset = .zero
            }
        } else {
            scale = 1.0
            offset = .zero
        }
        lastScale = 1.0
        lastOffset = .zero
    }
}

// MARK: - A large, fitted, zoomable image

/// An image as big as the space it's given: fitted, aspect ratio kept, no
/// padding of its own, resizing with the window. Pinch, pan and double-click as
/// in Generate. Zoom resets whenever `resetKey` changes — pass the identity of
/// what's shown (a style key, a row id), so paging to the next one starts at 100%
/// while a sharper copy replacing a thumbnail of the same picture doesn't.
struct ZoomableImageView<ResetKey: Equatable>: View {
    let image: NSImage
    let resetKey: ResetKey
    var cornerRadius: CGFloat = 8
    /// What dragging the unzoomed image hands to another app. Zoomed in, a drag
    /// pans instead.
    var dragItem: (() -> NSItemProvider)? = nil

    @State private var scale: CGFloat = 1.0
    @State private var offset: CGSize = .zero

    private var isZoomed: Bool { abs(scale - 1.0) > 0.01 }

    var body: some View {
        picture
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .scaleEffect(scale)
            .offset(offset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .modifier(ZoomPanGestures(scale: $scale, offset: $offset, panRequiresZoom: true))
            .onChange(of: resetKey) { _, _ in
                scale = 1.0
                offset = .zero
            }
    }

    @ViewBuilder private var picture: some View {
        let fitted = Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
        if let dragItem, !isZoomed {
            fitted.onDrag(dragItem)
        } else {
            fitted
        }
    }
}
