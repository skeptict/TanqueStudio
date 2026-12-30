import SwiftUI

/// An image's NSFW tag on its tile and in the large view's header. Safe shows nothing;
/// an unchecked image gets a quiet mark, so it doesn't pass for safe.
struct LibraryRatingBadge: View {
    let rating: LibraryIndex.Rating

    var body: some View {
        switch rating {
        case .safe:
            EmptyView()
        case .unchecked:
            Image(systemName: "questionmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 16, height: 16)
                .background(.black.opacity(0.4), in: Circle())
                .help("Not checked for NSFW yet")
                .accessibilityLabel("Not checked for NSFW")
        case .maybe, .nsfw:
            Text(rating == .nsfw ? "NSFW" : "MAYBE")
                .font(TanqueDS.Font.monoSemiBold(9))
                .foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(rating == .nsfw ? DashboardDS.red : DashboardDS.orange, in: Capsule())
                .fixedSize()
                .accessibilityLabel(rating.title)
        }
    }
}

/// NSFW, Maybe and Safe buttons for one image or a selection. Pressing the tag it
/// already has clears it.
struct LibraryRatingButtons: View {
    /// Nil for a selection, whose images may differ.
    let current: LibraryIndex.Rating?
    let onSet: (LibraryIndex.Rating) -> Void

    var body: some View {
        HStack(spacing: 6) {
            button(.nsfw, title: "NSFW", key: "N", color: DashboardDS.red)
            button(.maybe, title: "Maybe", key: "M", color: DashboardDS.orange)
            button(.safe, title: "Safe", key: "S", color: DashboardDS.green)
            if current == nil {
                Button("Clear") { onSet(.unchecked) }
                    .buttonStyle(.plain)
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted2)
            } else if current == .unchecked {
                Text("Not checked").font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted)
            }
        }
    }

    private func button(_ rating: LibraryIndex.Rating, title: String, key: String, color: Color) -> some View {
        let active = current == rating
        return Button { onSet(active ? .unchecked : rating) } label: {
            Text(title)
                .font(TanqueDS.Font.mono(11))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .foregroundStyle(active ? .white : color)
                .background(active ? color : .clear, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(active ? "Clear the tag" : "Tag as \(rating.title) (\(key))")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
