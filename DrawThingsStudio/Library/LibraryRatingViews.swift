import SwiftUI

/// The NSFW tag in the large view's header. Safe and unchecked show nothing: the
/// buttons beside it already say which.
struct LibraryRatingBadge: View {
    let rating: LibraryIndex.Rating

    var body: some View {
        if rating.isSensitive {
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

/// Everything a grid tile says about its image, in one line along the bottom: the
/// Keep/Delete mark on the left, the NSFW tag on the right. No strip when there's
/// nothing to say.
struct LibraryTileStrip: View {
    let item: LibraryIndex.Item
    /// Nearly every image starts out unchecked, so that's only worth saying while
    /// you're filtering by NSFW tag.
    let showsUnchecked: Bool

    private var ratingText: String? {
        switch item.rating {
        case .nsfw: return "NSFW"
        case .maybe: return "Maybe"
        case .safe: return showsUnchecked ? "Safe" : nil
        case .unchecked: return showsUnchecked ? "Not checked" : nil
        }
    }

    var body: some View {
        if item.flag != .none || ratingText != nil || !item.hasPrompt {
            HStack(spacing: 6) {
                if item.flag != .none {
                    Label(item.flag == .rejected ? "Delete" : "Keep", systemImage: item.flag == .rejected ? "xmark" : "checkmark")
                        .labelStyle(.titleAndIcon)
                        .accessibilityLabel(item.flag == .rejected ? "Marked for deletion" : "Marked to keep")
                } else if !item.hasPrompt {
                    Text("no metadata").foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 0)
                if let ratingText {
                    Text(ratingText)
                        .foregroundStyle(item.rating == .unchecked ? .white.opacity(0.75) : .white)
                        .accessibilityLabel(item.rating.title)
                }
            }
            .font(TanqueDS.Font.monoSemiBold(9.5))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.black.opacity(0.62))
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
