#if os(iOS)
import SwiftUI

/// The model's objects as the file has them, each with an eye to switch it off and on. Holding an eye shows only that one,
/// and tapping a name, or the model itself, finds the one in the other.
@available(iOS 18, *)
struct ObjectList: View {
    let viewing: Viewing
    let close: () -> Void
    /// The objects whose insides are listed.
    @State private var open: Set<Int> = []

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Objects").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !viewing.showing.isEverything { Button("Show All") { viewing.showEverything() }.font(.subheadline.weight(.medium)) }
                Button("Close Objects", systemImage: "xmark", action: close).labelStyle(.iconOnly).font(.body.weight(.medium)).frame(width: 44, height: 44).foregroundStyle(.primary)
            }
            .padding(.leading, 20).padding(.trailing, 6).padding(.top, 4)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 0) { ForEach(rows) { row($0).id($0.id) } }.padding(.horizontal, 8).padding(.bottom, 16)
                }
                .onChange(of: viewing.found) { _, found in
                    guard let found else { return }
                    open.formUnion(viewing.showing.path(found).dropFirst())
                    withAnimation(.easeOut(duration: 0.25)) { reader.scrollTo(found, anchor: .center) }
                }
            }
        }
        .background(.regularMaterial, in: .rect(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 8)
        .sensoryFeedback(.selection, trigger: viewing.showing)
        // With everything inside one object, a list of that one says nothing.
        .onAppear { if rows.count == 1 { open.insert(rows[0].id) } }
    }

    /// Those that aren't inside something closed.
    private var rows: [ModelObject] { viewing.showing.objects.filter { viewing.showing.path($0.id).dropFirst().allSatisfy(open.contains) } }

    private func row(_ object: ModelObject) -> some View {
        let isOn = viewing.showing.has(object.id), isFound = viewing.found == object.id
        return HStack(spacing: 0) {
            Group {
                if viewing.showing.hasInside(object.id) {
                    Button { if open.remove(object.id) == nil { open.insert(object.id) } } label: {
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).rotationEffect(.degrees(open.contains(object.id) ? 90 : 0)).frame(width: 32, height: 44).contentShape(.rect)
                    }
                    .accessibilityLabel("Inside \(object.name)").accessibilityValue(open.contains(object.id) ? "Open" : "Closed")
                } else { Color.clear.frame(width: 32, height: 44) }
            }
            Button { viewing.find(object.id) } label: {
                HStack(spacing: 10) {
                    Text(object.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if object.triangles > 0 { Text(ModelFacts.count(object.triangles)).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel(object.name).accessibilityHint("Lights it up on the model").accessibilityAddTraits(isFound ? .isSelected : [])
            Image(systemName: isOn ? "eye" : "eye.slash").frame(width: 48, height: 44).contentShape(.rect)
                .onTapGesture { viewing.toggle(object.id) }
                .onLongPressGesture(minimumDuration: 0.4) { viewing.only(object.id) }
                .accessibilityElement().accessibilityAddTraits(.isButton)
                .accessibilityLabel(isOn ? "Hide \(object.name)" : "Show \(object.name)")
                .accessibilityAction { viewing.toggle(object.id) }
                .accessibilityAction(named: "Show Only This") { viewing.only(object.id) }
        }
        .font(.subheadline)
        .buttonStyle(.plain)
        .opacity(isOn ? 1 : 0.45)
        .padding(.leading, CGFloat(min(object.depth, 6)) * 18)
        .background { if isFound { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.tint.opacity(0.18)) } }
    }
}

/// How the viewer runs, twice a second.
@available(iOS 18, *)
struct Measures: View {
    let viewing: Viewing

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                ForEach(viewing.measures, id: \.name) { line in
                    GridRow { Text(line.name).foregroundStyle(.secondary); Text(line.value).monospacedDigit() }
                }
            }
            .font(.caption)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: .rect(cornerRadius: 16, style: .continuous))
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine).accessibilityLabel("Stats")
        .onAppear { viewing.meter.isOn = true }
        .onDisappear { viewing.meter.isOn = false }
    }
}
#endif
