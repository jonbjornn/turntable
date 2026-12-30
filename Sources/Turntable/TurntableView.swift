#if os(iOS)
import SwiftUI

/// A 3D model that fills the screen, to turn with a finger and look at one layer at a time.
///
/// One finger turns it, two move and zoom, and a double tap goes in on a spot or back to all of it. A strip of small
/// pictures switches between layers: tap to stay on one, hold to only peek at it. A model made of several objects has a list
/// of them, to switch them off and on. The top left corner is free for a button of the app's own, such as one that closes
/// the view.
@available(iOS 18, *)
public struct TurntableView<Leading: View>: View {
    private let url: URL
    private let portrait: ((CGImage) -> Void)?
    private let leading: Leading

    @State private var viewing = Viewing()
    @State private var showsFacts = false
    @State private var listsObjects = false
    @State private var showsMeasures = false
    @State private var listEdge = CGFloat.zero
    @State private var notice: String?
    @State private var frame = CGRect.zero
    @State private var topEdge = CGFloat.zero
    @State private var bottomEdge = CGFloat.zero
    @State private var stripEdge = CGFloat.zero
    @Environment(\.verticalSizeClass) private var heightClass

    /// Shows the GLB file at `url`, which has to be on the device. `leading` goes in the top left corner. With `portrait`, it
    /// hands over a picture of the model, 600 by 800, once it's open: something to show for the model in a list.
    public init(_ url: URL, @ViewBuilder leading: () -> Leading = { EmptyView() }, portrait: ((CGImage) -> Void)? = nil) {
        self.url = url
        self.portrait = portrait
        self.leading = leading()
    }

    public var body: some View {
        ZStack {
            Color(.sRGB, white: viewing.backdrop.shade).ignoresSafeArea()
            StageView(viewing: viewing, top: isLow ? 0 : max(0, topEdge - frame.minY), bottom: max(0, frame.maxY - (isListBelow ? listEdge : isLow ? stripEdge : bottomEdge)),
                      trailing: isListBeside ? Self.listWidth + 8 : 0, finds: listsObjects)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityLabel("3D model")
                .accessibilityValue(viewing.shown.name)
                .accessibilityAdjustableAction { way in
                    let all = Side.allCases, now = viewing.side.flatMap(all.firstIndex) ?? 0
                    viewing.go(to: all[(now + (way == .increment ? 1 : all.count - 1)) % all.count].orbit)
                }
            state
            VStack(spacing: 0) {
                topBar.onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { topEdge = $0 }
                if showsMeasures { Measures(viewing: viewing).padding(.horizontal, 16).padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading) }
                Spacer(minLength: 0)
                dock.onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { bottomEdge = $0 }
                    .opacity(isListBelow ? 0 : 1).allowsHitTesting(!isListBelow).accessibilityHidden(isListBelow)
            }
            .padding(.trailing, isListBeside ? Self.listWidth + 8 : 0)
            if listsObjects {
                ObjectList(viewing: viewing) { listsObjects = false }
                    .frame(width: isListBeside ? Self.listWidth : nil, height: isListBeside ? nil : frame.height * 0.44)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { listEdge = $0 }
                    .padding(isListBeside ? 8 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isListBeside ? .trailing : .bottom)
                    .transition(.move(edge: isListBeside ? .trailing : .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.25), value: listsObjects)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .environment(\.colorScheme, viewing.backdrop == .light ? .light : .dark)
        .task(id: url) { await viewing.open(url, portrait: portrait) }
        .sheet(isPresented: $showsFacts) { FactsSheet(viewing: viewing) }
        .sensoryFeedback(.selection, trigger: viewing.layer)
        .sensoryFeedback(.impact(weight: .light), trigger: viewing.peek) { _, new in new != nil }
    }

    /// On a phone on its side, where everything but the strip goes into the corners and leaves the middle to the model.
    private var isLow: Bool { heightClass == .compact }

    /// The list goes beside the model where there's room, and else in place of the strip.
    private var isListBeside: Bool { listsObjects && frame.width > 700 }
    private var isListBelow: Bool { listsObjects && frame.width <= 700 }
    private static var listWidth: CGFloat { 320 }

    @ViewBuilder private var state: some View {
        switch viewing.phase {
        case .opening:
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text("Opening the model").font(.footnote).foregroundStyle(.secondary)
            }
        case .open:
            EmptyView()
        case .failed(let why):
            ContentUnavailableView("Can't show this model", systemImage: "cube.transparent", description: Text(why))
        }
    }

    // MARK: - Around the model

    private var topBar: some View {
        HStack(spacing: 8) {
            leading
            Spacer(minLength: 0)
            if let facts = viewing.facts, facts.objects.count > 1 {
                RoundButton("Objects", symbol: "list.bullet.indent", value: listsObjects ? "Shown" : "") { listsObjects.toggle() }
            }
            if viewing.facts != nil {
                RoundButton("Maps and numbers", symbol: "info") { showsFacts = true }
            }
            if viewing.phase == .open {
                RoundButton("Light", symbol: "sun.max", value: viewing.light.name) { viewing.light = viewing.light.next; say(viewing.light.name) }
                RoundButton("Backdrop", symbol: "circle.lefthalf.filled", value: viewing.backdrop.name) { viewing.backdrop = viewing.backdrop.next; say(viewing.backdrop.name) }
                RoundButton("Stats", symbol: "gauge.with.dots.needle.50percent", value: showsMeasures ? "Shown" : "") { showsMeasures.toggle() }
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .overlay(alignment: .bottom) {
            if let notice {
                Text(notice).font(.footnote.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 8)
                    .glass(in: .capsule).fixedSize().offset(y: 44).transition(.opacity).accessibilityHidden(true)
            }
        }
        .task(id: notice) {
            guard notice != nil, (try? await Task.sleep(for: .seconds(1.3))) != nil else { return }
            withAnimation(.easeOut(duration: 0.3)) { notice = nil }
        }
    }

    private func say(_ words: String) { withAnimation(.easeOut(duration: 0.15)) { notice = words } }

    /// It has its place from the start, though it only shows once the layers are there. So the model comes up where it stays.
    private var dock: some View {
        let isReady = viewing.facts != nil, layers = viewing.facts?.layers ?? [.full]
        return VStack(spacing: 10) {
            if isLow {
                HStack { sides; Spacer(minLength: 12); caption }.padding(.horizontal, 16)
            } else {
                caption
                sides
            }
            ViewThatFits(in: .horizontal) {
                strip(layers)
                // The chosen layer comes to the middle, also when it was chosen among the maps.
                ScrollViewReader { reader in
                    ScrollView(.horizontal) { strip(layers) }.scrollIndicators(.hidden)
                        .onChange(of: viewing.layer) { _, layer in withAnimation(.easeOut(duration: 0.25)) { reader.scrollTo(layer.id, anchor: .center) } }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { stripEdge = $0 }
        }
        .padding(.bottom, 6)
        .animation(.easeOut(duration: 0.15), value: viewing.shown)
        .opacity(isReady ? 1 : 0)
        .animation(.easeOut(duration: 0.25), value: isReady)
        .allowsHitTesting(isReady)
        .accessibilityHidden(!isReady)
    }

    @ViewBuilder private var caption: some View {
        if viewing.shown != .full {
            Text("\(Text(viewing.shown.name).fontWeight(.semibold))  \(viewing.shown.meaning)")
                .font(.footnote).foregroundStyle(.primary)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .glass(in: .capsule)
                .transition(.opacity)
        }
    }

    private var sides: some View {
        HStack(spacing: 0) {
            ForEach(Side.allCases, id: \.self) { side in
                Button { viewing.go(to: side.orbit) } label: {
                    Text(side.name)
                        .font(.footnote.weight(viewing.side == side ? .semibold : .regular))
                        .padding(.horizontal, 13).frame(minHeight: 32)
                        .background { if viewing.side == side { Capsule().fill(.primary.opacity(0.18)) } }
                        .padding(.vertical, 4)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(side.name) side")
                .accessibilityAddTraits(viewing.side == side ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
        .glass(in: .capsule)
        .animation(.easeOut(duration: 0.15), value: viewing.side)
    }

    private func strip(_ layers: [Layer]) -> some View {
        HStack(spacing: 8) { ForEach(layers) { LayerTile(viewing: viewing, layer: $0) } }.padding(.horizontal, 16)
    }
}

// MARK: - Pieces

/// One layer in the strip, as the model looks in it now.
@available(iOS 18, *)
private struct LayerTile: View {
    let viewing: Viewing
    let layer: Layer
    @State private var wait: Task<Void, Never>?
    @State private var hasPeeked = false

    var body: some View {
        let isChosen = viewing.layer == layer, shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        // Letting go after a peek isn't a tap.
        Button { if !hasPeeked { viewing.layer = layer } } label: {
            VStack(spacing: 4) {
                Color(.sRGB, white: viewing.backdrop.shade)
                    .overlay { if let picture = viewing.previews[layer] { Image(decorative: picture, scale: 1).resizable() } }
                    .frame(width: Viewing.previewSize.width, height: Viewing.previewSize.height)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.2)), lineWidth: isChosen ? 2.5 : 1) }
                Text(layer.name).font(.caption2.weight(isChosen ? .semibold : .regular)).foregroundStyle(isChosen ? .primary : .secondary).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(Pressed { $0 ? press() : letGo() })
        .accessibilityLabel(layer.name)
        .accessibilityHint(layer.meaning)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func press() {
        hasPeeked = false
        wait = Task {
            guard (try? await Task.sleep(for: .milliseconds(180))) != nil else { return }
            hasPeeked = true
            viewing.peek = layer
        }
    }

    private func letGo() {
        wait?.cancel()
        if viewing.peek == layer { viewing.peek = nil }
    }

    private struct Pressed: ButtonStyle {
        let changed: (Bool) -> Void
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.scaleEffect(configuration.isPressed ? 0.96 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .onChange(of: configuration.isPressed) { _, pressed in changed(pressed) }
        }
    }
}

@available(iOS 18, *)
struct RoundButton: View {
    let name: String, symbol: String, value: String, action: () -> Void

    init(_ name: String, symbol: String, value: String = "", action: @escaping () -> Void) {
        self.name = name; self.symbol = symbol; self.value = value; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 44, height: 44).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glass(in: .circle)
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }
}

/// The file's maps and its numbers, in no more height than they need, so that the model stays in view.
@available(iOS 18, *)
private struct FactsSheet: View {
    let viewing: Viewing
    @Environment(\.dismiss) private var dismiss
    @State private var height = 260.0

    var body: some View {
        ScrollView {
            if let facts = viewing.facts {
                VStack(alignment: .leading, spacing: 18) {
                    if !facts.maps.isEmpty {
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: 12) { ForEach(facts.maps, content: map) }.padding(.horizontal, 20)
                        }
                        .scrollIndicators(.hidden)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 16, alignment: .topLeading)], alignment: .leading, spacing: 14) {
                        ForEach(facts.lines, id: \.name) { line in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.name).font(.caption).foregroundStyle(.secondary)
                                Text(line.value).font(.subheadline.weight(.medium)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.top, 26).padding(.bottom, 14)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled)
    }

    /// A map, which leads to the layer that shows it.
    private func map(_ map: ModelFacts.Map) -> some View {
        Menu {
            ForEach(ModelFacts.Use.allCases.filter(map.uses.contains), id: \.self) { use in
                Button(use.name) { show(use.layer) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Color.gray.opacity(0.2).overlay { if let picture = viewing.maps[map.id] { Image(decorative: picture, scale: 1).resizable().scaledToFill() } }
                    .frame(width: 78, height: 78).clipShape(.rect(cornerRadius: 10))
                Text(map.name).font(.caption.weight(.medium)).foregroundStyle(.primary).frame(width: 78, alignment: .leading).multilineTextAlignment(.leading)
                Text(verbatim: "\(map.width) × \(map.height)").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }
        } primaryAction: {
            if let use = ModelFacts.Use.allCases.first(where: map.uses.contains) { show(use.layer) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(map.name), \(map.width) by \(map.height)"))
        .accessibilityHint("Shows it on the model")
    }

    private func show(_ layer: Layer) {
        viewing.layer = layer
        dismiss()
    }
}

@available(iOS 18, *)
extension View {
    /// Liquid Glass from iOS 26, a frosted material before it.
    @ViewBuilder func glass(in shape: some Shape) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }
}

@available(iOS 18, *)
#Preview {
    TurntableView(URL(fileURLWithPath: "/tmp/model.glb"))
}
#endif
