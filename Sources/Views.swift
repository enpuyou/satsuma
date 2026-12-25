import SwiftUI
import AppKit

// MARK: - Colours and type

/// A colour that is Satsuma's own in the window and the system's in the menu bar panel, which sits on the system's glass.
struct Ink: ShapeStyle {
    let window: Color, panel: Color
    func resolve(in e: EnvironmentValues) -> Color { e.inPanel ? panel : window }
}
private struct InPanel: EnvironmentKey { static let defaultValue = false }
/// How far the window is from one column (0) to two (1). It is only in between while it is dragged or moves by itself.
private struct Unfolded: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues { var unfolded: CGFloat { get { self[Unfolded.self] } set { self[Unfolded.self] = newValue } } }
extension EnvironmentValues { var inPanel: Bool { get { self[InPanel.self] } set { self[InPanel.self] = newValue } } }

enum Paint {
    private static func pair(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }
    private static func hex(_ v: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(v >> 16) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: alpha)
    }
    static let background = pair(hex(0xfffef7), hex(0x171c36))
    static let paper = Color(nsColor: background)
    static let text = Ink(window: Color(nsColor: pair(hex(0x1d1d1b), hex(0xeceaf0))), panel: Color(nsColor: .labelColor))
    static let quiet = Ink(window: Color(nsColor: pair(hex(0x66645b), hex(0x9ba1c2))), panel: Color(nsColor: .secondaryLabelColor))
    static let error = Ink(window: Color(nsColor: pair(hex(0xa63721), hex(0xf0957f))), panel: Color(nsColor: .systemRed))
    static let line = Color(nsColor: pair(hex(0, 0.13), hex(0xffffff, 0.16)))
    static let hover = Ink(window: Color(nsColor: pair(hex(0xf4f1e4), hex(0x20264a))), panel: Color(nsColor: .quaternaryLabelColor))
    static let side = Color(nsColor: pair(hex(0xf4f1e4), hex(0x11152b)))             // the wide window's list, and whatever isn't running
    static let sideHover = Color(nsColor: pair(hex(0xece8d8), hex(0x1a1f3d)))
    static let chosen = Color(nsColor: pair(hex(0xe3dfcc), hex(0x262c52)))           // the selected row there
    static let edge = Color(nsColor: pair(hex(0, 0.1), hex(0xffffff, 0.2)))          // around an icon
    static let plate = Color(nsColor: pair(hex(0xe8e5d6), hex(0xeceaf0)))            // behind one that isn't square
    static let darkPlate = Color(nsColor: hex(0x262c52))
    static let raised = Ink(window: Color(nsColor: pair(hex(0xfffef7), hex(0x262c52))), panel: Color(nsColor: .windowBackgroundColor))
    static let focus = Color(nsColor: pair(hex(0x3c4a9e), hex(0xaab4e6)))
    static let shadow = Color(nsColor: pair(hex(0, 0.16), hex(0, 0.24)))

    private typealias LCH = (Double, Double, Double)
    private static let full: [LCH] = [(0.8, 0.135, 85), (0.7, 0.115, 158), (0.7, 0.13, 38), (0.74, 0.1, 238), (0.76, 0.1, 2),
                                      (0.68, 0.125, 282), (0.73, 0.09, 200), (0.78, 0.12, 118), (0.72, 0.12, 325), (0.76, 0.12, 60)]
    static let marks = full.map { Color(nsColor: oklch($0)) }

    private static func oklch(_ v: LCH) -> NSColor {
        let a = v.1 * cos(v.2 * .pi / 180), b = v.1 * sin(v.2 * .pi / 180)
        let l = pow(v.0 + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(v.0 - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(v.0 - 0.0894841775 * a - 1.2914855480 * b, 3)
        func srgb(_ x: Double) -> CGFloat { CGFloat(min(1, max(0, x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055))) }
        return NSColor(srgbRed: srgb(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                       green: srgb(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                       blue: srgb(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s), alpha: 1)
    }
}

extension Font {
    static let name = Font.system(size: 13, weight: .medium)
    static let version = Font.system(size: 13)
    static let small = Font.system(size: 12).monospacedDigit()
    static let strong = Font.system(size: 12, weight: .medium)
}

/// Shared edges: every name, line of text and button in the window starts at `text`.
enum Edge { static let side: CGFloat = 20, text: CGFloat = 50, menuSide: CGFloat = 14, menuText: CGFloat = 44 }

/// A full-width line in the menu bar panel, like the last line of the system's own panels.
struct PanelButton: View {
    let text: String, action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Text(text).font(.version).foregroundStyle(Paint.text)
                .padding(.leading, Edge.menuSide - 6).frame(maxWidth: .infinity, alignment: .leading).frame(height: PanelButton.height)
                .background(over ? AnyShapeStyle(Paint.hover) : AnyShapeStyle(Color.clear), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.horizontal, 6).onHover { over = $0 }
    }
    static let height: CGFloat = 30
}

/// A plain word that acts as a button.
struct TextButton: View {
    let text: String, color: AnyShapeStyle, font: Font, action: () -> Void
    init(_ text: String, color: some ShapeStyle = Paint.quiet, font: Font = .small, action: @escaping () -> Void) {
        self.text = text; self.color = AnyShapeStyle(color); self.font = font; self.action = action
    }
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Text(text).font(font).foregroundStyle(over ? AnyShapeStyle(Paint.text) : color).underline(over).fixedSize()
                .frame(minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
    }
}

struct IconButton: View {
    let symbol: String, label: String, action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(over ? Paint.text : Paint.quiet)
                .frame(width: 27, height: 28, alignment: .trailing).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.help(label).accessibilityLabel(label)
    }
}

// MARK: - A row

/// An app's icon, or a plain tile in its colour: full when running, faded when closed, breathing while it starts.
struct Tile: View {
    enum Tone { case closed, starting, running }
    var icon: AppIcon?
    let shade: Int?, tone: Tone
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var breath = false
    /// Icons keep more of their strength, because many are dark and would sink into the indigo.
    private var faded: Double { icon == nil ? 0.6 : 0.75 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
        Group {
            if let icon {
                if icon.fills { Image(nsImage: icon.image).resizable().interpolation(.high).overlay(shape.strokeBorder(Paint.edge, lineWidth: 0.75)) }
                else {
                    (icon.light ? Paint.darkPlate : Paint.plate)
                        .overlay { Image(nsImage: icon.image).resizable().interpolation(.high).frame(width: 12, height: 12) }
                }
            } else { shade.map { Paint.marks[$0] } ?? Paint.quiet.window.opacity(0.55) }
        }
        .frame(width: 18, height: 18)
        .clipShape(shape)
        .compositingGroup()
        .opacity(tone == .running ? 1 : tone == .closed || breath ? faded : 1)
        .animation(tone == .starting && breath && !calm ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true) : Model.curve(0.35), value: breath)
        .animation(Model.curve(0.35), value: tone)
        .onChange(of: tone, initial: true) { breath = tone == .starting && !calm }
        .accessibilityHidden(true)
    }
}

extension Model {
    func tone(_ r: Row) -> Tile.Tone {
        guard let t = r.tool else { return .running }
        if let p = pending[t.id] { return p.hasSuffix("topping") ? .closed : .starting }
        switch status(t).phase {
        case .running, .outside: return .running
        case .starting: return .starting
        case .stopped where hasVersions(t): return .running   // the app is on, only not this copy of it
        default: return .closed
        }
    }
    func icon(_ r: Row) -> AppIcon? { (r.parent ?? r.tool).flatMap { icons[$0.id] } }
}

struct RowView: View {
    @EnvironmentObject var model: Model
    let row: Row
    var inMenuBar = false, hovered = false
    @Environment(\.controlActiveState) private var active
    @Environment(\.unfolded) private var unfolded

    var body: some View {
        let wide = model.wide && !inMenuBar
        let t = row.tool, lifted = model.lifted == row.id && !inMenuBar
        let chosen = !inMenuBar && (model.selected == row.id || model.firstMatch?.id == row.id)
        let showWords = (hovered || chosen && !wide) && !lifted && model.flash[row.id] == nil
        let up = t.map(model.isUp) ?? true, failed = t.map(model.isFailed) ?? false
        let all = model.words(row), stops = all.contains { $0.act == .stop }
        // In the panel a click on the row already opens it, so only Stop needs a word.
        let words = wide ? all.filter { [.main, .start, .forget].contains($0.act) } : all.filter { !inMenuBar || ![.hide, .unhide].contains($0.act) && ($0.act != .info || failed) && !(stops && $0.act == .main) }
        let gap: CGFloat = wide && words.count < 2 ? 4 : 14
        let side = inMenuBar ? Edge.menuSide : Edge.side, rhythm = inMenuBar ? Rhythm.menu : .window

        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: lifted || inMenuBar ? 7 : 0)
                .fill(wide && unfolded < 1 ? AnyShapeStyle(Paint.chosen.opacity(chosen ? unfolded : 0))
                      : wide && !lifted ? AnyShapeStyle(chosen ? active == .inactive ? Paint.sideHover : Paint.chosen : hovered ? Paint.sideHover : Paint.side)
                      : AnyShapeStyle(plate(lifted: lifted, marked: hovered || chosen)))
                .shadow(color: lifted ? Paint.shadow : .clear, radius: lifted ? 9 : 0, y: lifted ? 6 : 0)
                .padding(.horizontal, lifted || inMenuBar ? 6 : 0)
                .animation(.easeOut(duration: 0.12), value: lifted)
            Color.clear.contentShape(Rectangle()).onTapGesture {
                    if wide { model.click({ model.closePanel(); model.select(row.id) }, twice: { model.act(.main, row) }) } else { model.act(.main, row, inMenuBar: inMenuBar) }
                }
                .allowsWindowActivationEvents(true)   // one click is enough when another app is in front
            if !row.isVersion {
                Tile(icon: model.icon(row), shade: t?.shade, tone: model.tone(row)).padding(.leading, side).allowsHitTesting(false)
            }
            HStack(alignment: .firstTextBaseline, spacing: gap) {
                // The branch shortens, and gives way altogether once there is no room for a readable part of it.
                ViewThatFits(in: .horizontal) {
                    if !wide || unfolded < 1, let b = model.branch(row) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            title(up || failed || model.pending[row.id] != nil).fixedSize()
                            Text(b).font(.small).foregroundStyle(Paint.quiet).lineLimit(1).truncationMode(.tail)
                                .frame(minWidth: 44, idealWidth: 44, maxWidth: .infinity, alignment: .leading)
                                .opacity(wide ? max(0, 1 - unfolded * 2.5) : 1)
                        }
                    }
                    title(up || failed || model.pending[row.id] != nil)
                }
                .allowsHitTesting(false)
                Spacer(minLength: 0)
                Text("").font(.small).frame(width: 0, height: 28).padding(.leading, -gap)   // keeps the line still when the words appear
                if showWords, !words.isEmpty {
                    ForEach(Array(words.enumerated()), id: \.element.act) { i, w in
                        TextButton(w.text, color: i == 0 && w.act != .stop ? Paint.text : Paint.quiet) { model.act(w.act, row, inMenuBar: inMenuBar) }
                    }
                } else {
                    Text(wide ? short : model.says(row)).font(.small)
                        .foregroundStyle(failed && model.flash[row.id] == nil ? Paint.error : loud || wide && chosen ? Paint.text : Paint.quiet)
                        .lineLimit(1).fixedSize().allowsHitTesting(false)
                }
            }
            .padding(.leading, inMenuBar ? Edge.menuText : Edge.text).padding(.trailing, side)
            if model.selected == row.id, !inMenuBar, !wide {
                RoundedRectangle(cornerRadius: 5).strokeBorder(Paint.focus, lineWidth: 1.5)
                    .padding(.horizontal, 10).padding(.vertical, row.isVersion ? 1 : 4).allowsHitTesting(false)
            }
        }
        .frame(height: row.isVersion ? rhythm.version : rhythm.app)
        .geometryGroup()   // so the tile, name and plate travel as one piece
        .overlay { MenuArea(rightClick: true, lines: { model.menu(row) }) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([row.name, row.isVersion ? row.label : model.branch(row)].compactMap { $0 }.joined(separator: ", version "))
        .accessibilityValue(up && model.pending[row.id] == nil ? "Running, \(model.says(row))" : model.says(row).isEmpty ? "Stopped" : model.says(row))
        .accessibilityAddTraits(wide && chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { if wide { model.closePanel(); model.select(row.id) } else { model.act(.main, row, inMenuBar: inMenuBar) } }
        .accessibilityActions {
            ForEach(model.words(row).filter { wide || $0.act != .main }, id: \.act) { w in Button(w.text) { model.act(w.act, row, inMenuBar: inMenuBar) } }
        }
    }

    /// The wide window's list is narrower, and its page has the rest.
    private var short: String {
        if row.tool.map(model.isFailed) == true, model.flash[row.id] == nil { return "Failed" }
        return model.isOlder(row) && model.flash[row.id] == nil && model.pending[row.id] == nil ? "Older" : model.says(row)
    }
    private func plate(lifted: Bool, marked: Bool) -> Ink {
        lifted ? Paint.raised : marked ? Paint.hover : Ink(window: Paint.paper, panel: .clear)
    }
    private func title(_ bright: Bool) -> some View {
        Text(row.label).font(row.isVersion ? .version : .name).foregroundStyle(bright ? Paint.text : Paint.quiet)
            .lineLimit(1).truncationMode(.tail)
    }
    private var loud: Bool {
        model.pending[row.id] != nil || row.tool.map { model.status($0).phase == .starting || (!model.isApproved($0) && !model.isUp($0) && !model.isTucked($0)) } == true
    }
}

// MARK: - The main window

struct HubView: View {
    @EnvironmentObject var model: Model
    @FocusState private var searching: Bool
    @State private var pointer: CGFloat?
    @State private var scrolled: CGFloat = 0
    @State private var seen: CGFloat = 0     // how much of the list is in view
    @State private var size = CGSize.zero
    @State private var card: CGFloat = 0
    @State private var position = ScrollPosition(edge: .top)
    private let row = Rhythm.window.app
    private let limit: CGFloat = 420    // a longer list scrolls

    var body: some View {
        ZStack(alignment: .top) {
            Paint.paper
            if model.wide { columns } else { VStack(spacing: 0) {
                bar
                ZStack(alignment: .top) {
                    VStack(spacing: 0) { list; footer }
                    if model.panel != nil {
                        Paint.paper.transition(.identity)   // covers the list at once, so only the panel's own text fades
                        panel.transition(.asymmetric(insertion: .opacity, removal: .identity))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: panelKey)
            } }
            if let q = model.question, !q.inMenuBar { questionCard(q) }
        }
        .coordinateSpace(.named("window"))
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)   // anything taller than the window runs off its foot, never its top
        .ignoresSafeArea()
        .onContinuousHover { _ in model.pointerMoved() }
        .onChange(of: height, initial: true) { MainWindow.shared.fit(height, animated: true) }
        .onChange(of: model.query) { searching = model.query != nil }
        .onChange(of: model.toTop) { withAnimation(model.moveTime > 0 ? Model.curve(model.moveTime).delay(0.12) : nil) { position.scrollTo(edge: .top) } }
        .onChange(of: model.selected) {
            guard let id = model.selected, let place = model.places[id] else { return }
            if place.y < scrolled { position.scrollTo(y: place.y) }
            else if place.y + place.height > scrolled + seen { position.scrollTo(y: place.y + place.height - seen) }
        }
    }

    private var panelKey: String {
        switch model.panel { case .none: return ""; case .info(let id): return id; case .form: return "form" }
    }

    // MARK: Two columns

    /// Everything here follows from the window's width alone, so it moves with the pointer while the window is dragged:
    /// the list narrows a little, and the page comes out from behind the window's edge at its full size.
    private var columns: some View {
        GeometryReader { g in
            let t = model.folding ? MainWindow.unfolded(g.size.width) : 1
            let list = MainWindow.width + (MainWindow.listWidth - MainWindow.width) * t
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    bar
                    self.list
                    if hides, model.startedHere > 0 || hasNews {
                        HStack(spacing: 14) { hiddenLine }.font(.small).foregroundStyle(Paint.quiet)
                            .padding(.leading, footEdge(t)).padding(.trailing, Edge.side).frame(height: 30 + second).padding(.bottom, 10 * (1 - t))
                    }
                    foot(t)
                }
                .frame(width: list).background(Paint.side.opacity(t))
                .overlay(alignment: .trailing) { Paint.line.frame(width: 1).opacity(t) }
                page(tight: g.size.width < 800)
                    .frame(width: max(g.size.width - list, MainWindow.least.width - MainWindow.listWidth)).frame(maxHeight: .infinity, alignment: .top)
                    .background(Paint.side).opacity(min(1, max(0, (t - 0.05) / 0.6)))
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading).clipped()
            .environment(\.unfolded, t)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
    }
    private func footEdge(_ t: CGFloat) -> CGFloat { Edge.text + (Edge.side - Edge.text) * t }

    @ViewBuilder private func page(tight: Bool) -> some View {
        if case .form = model.panel, model.draft != nil { FormView(wide: true).background(Paint.paper) }
        else if let r = model.rowOf(model.selected) { PageView(row: r, tight: tight).id((r.parent ?? r.tool)?.id ?? r.id) }
        else { Color.clear }
    }

    /// The foot of the list: news first, then how many apps Satsuma itself started.
    @ViewBuilder private func foot(_ t: CGFloat) -> some View {
        let here = model.startedHere
        HStack(spacing: 14) {
            if hasNews { news }
            else if here > 0 {
                Text("\(here) started by Satsuma")
                Spacer(minLength: 0)
                TextButton(here == 1 ? "Stop" : here == 2 ? "Stop both" : "Stop all") { model.stopAll() }
            } else if hides { hiddenLine }
        }
        .font(.small).foregroundStyle(Paint.quiet).padding(.leading, footEdge(t)).padding(.trailing, Edge.side).frame(minHeight: 30).padding(.bottom, 10)
        .opacity(here > 0 && !hasNews ? t : 1)   // the narrow window doesn't have this line, so it comes and goes with the width
        .frame(height: here > 0 && !hasNews && t < 1 ? 40 * t : nil, alignment: .top).clipped()
    }

    // MARK: Heights

    private var listHeight: CGFloat { min(max(row, model.listTall), limit) }
    private var hides: Bool { model.hiddenCount + model.cleanedCount > 0 && model.query?.isEmpty != false }
    private var hasNews: Bool { model.listError != nil || model.notice != nil || !model.offer.isEmpty }
    /// Hidden apps and cleaned up versions have a line each.
    private var second: CGFloat { hides && model.hiddenCount > 0 && model.cleanedCount > 0 ? 24 : 0 }
    private var hasFooter: Bool { hasNews || hides }
    private var height: CGFloat {
        var h: CGFloat
        switch model.panel {
        case .info(let id): h = 44 + (model.ordered.first { $0.id == id }.map { InfoView.height($0, model) } ?? 376)
        case .form: h = 44 + FormView.height(model.draft)
        case .none: h = 44 + listHeight + (hasFooter ? 42 + second : model.listTall > limit ? 0 : 10)
        }
        if let q = model.question, !q.inMenuBar { h = max(h, cardTop(q) + card + 16) }
        return h
    }

    // MARK: Parts

    private var bar: some View {
        HStack(spacing: 0) {
            if model.query != nil {
                TextField("Search", text: Binding(get: { model.query ?? "" }, set: { model.query = $0; model.arrange(animated: false) }))
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Paint.text)
                    .focused($searching).padding(.leading, 91).onAppear { searching = true }
                if let first = model.firstMatch {
                    Text(model.wide ? "Return" : "Return to \(model.verb(first))").font(.small).foregroundStyle(Paint.quiet).fixedSize()
                }
                IconButton(symbol: "xmark", label: "Close search") { model.closeSearch() }
            } else {
                Spacer()
                IconButton(symbol: "magnifyingglass", label: "Search") { model.search() }
                IconButton(symbol: "plus", label: "Add an app") { model.newApp() }
            }
        }
        .padding(.trailing, 18).frame(height: 44)   // the symbols have 2 points of their own at the edge
    }

    private var list: some View {
        ScrollView(.vertical) {
            ZStack(alignment: .topLeading) {
                ForEach(model.rows) { r in
                    let place = model.places[r.id] ?? Place(y: 0, height: row)
                    RowView(row: r, hovered: hovered == r.id)
                        .offset(y: place.y)
                        .animation(place.move, value: place.y)
                        .zIndex(model.raised == r.id ? 1 : 0)
                        .transition(model.query != nil ? .identity : .opacity.animation(.easeOut(duration: 0.2)))
                }
                if model.rows.isEmpty { empty }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: max(row, model.listTall), alignment: .top)
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                if case .active(let p) = phase { pointer = p.y } else { pointer = nil }
            }
        }
        .scrollIndicators(.never)
        .scrollPosition($position)
        .scrollDisabled(!model.wide && model.listTall <= limit)
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in scrolled = y }
        .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, h in seen = h }
        .frame(minHeight: 0, idealHeight: listHeight, maxHeight: model.wide ? .infinity : listHeight)
    }

    private var hovered: String? {
        guard !model.still, model.question == nil, let pointer else { return nil }
        return model.rows.first { r in model.places[r.id].map { pointer >= $0.y && pointer < $0.y + $0.height } ?? false }?.id
    }

    @ViewBuilder private var empty: some View {
        if let q = model.query, !q.isEmpty {
            Text("Nothing called “\(q)”").font(.small).foregroundStyle(Paint.quiet).lineLimit(1).padding(.leading, Edge.text).frame(height: row)
        } else if model.tools.isEmpty, model.listError == nil {
            Button { model.newApp() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "plus").font(.system(size: 13)).frame(width: 18)
                    Text("Add your first app").font(.name)
                    Spacer()
                    Text("Choose a folder").font(.small).foregroundStyle(Paint.quiet)
                }
                .foregroundStyle(Paint.text).padding(.horizontal, Edge.side).frame(height: row).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 14) { if hasNews { news } else if hides { hiddenLine } }
            .font(.small).foregroundStyle(Paint.quiet).padding(.leading, Edge.text).padding(.trailing, Edge.side)
            .frame(height: hasFooter ? 36 + second : 0).background(Paint.paper)
    }

    @ViewBuilder private var hiddenLine: some View {
        VStack(spacing: 0) {
            if model.hiddenCount > 0 { tucked(model.hiddenCount, "hidden", model.showHidden) { model.toggleHidden() } }
            if model.cleanedCount > 0 { tucked(model.cleanedCount, "cleaned up", model.showCleaned) { model.toggleCleaned() } }
        }
    }
    private func tucked(_ count: Int, _ what: String, _ shown: Bool, _ toggle: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Text(shown ? "Showing \(count) \(what)" : "\(count) \(what)")
            Spacer(minLength: 0)
            TextButton(shown ? "Show fewer" : "Show", action: toggle)
        }
        .frame(height: 24)
    }

    @ViewBuilder private var news: some View {
            if let e = model.listError {
                Text(e).lineLimit(2); Spacer(minLength: 0); TextButton("Open file", color: Paint.text, font: .strong) { model.openList() }
            } else if let n = model.notice {
                Text(n.text).lineLimit(model.wide ? 4 : 2).minimumScaleFactor(0.9)
                Spacer(minLength: 0)
                if let a = n.action { TextButton(a, color: Paint.text, font: .strong) { model.answerNotice() } }
            } else if !model.offer.isEmpty {
                Text(model.wide ? "\(model.offer.count) \(model.offer.count == 1 ? "was" : "were") running"
                     : "\(model.offer.count) app\(model.offer.count == 1 ? " was" : "s were") running before").lineLimit(1)
                Spacer(minLength: 0)
                TextButton("Not now") { model.dismissOffer() }
                TextButton("Start again", color: Paint.text, font: .strong) { model.startOffered() }
            }
    }

    @ViewBuilder private var panel: some View {
        switch model.panel {
        case .info(let id): if let r = model.ordered.first(where: { $0.id == id }) { InfoView(row: r) } else { Color.clear.onAppear { model.closePanel() } }
        case .form: if model.draft != nil { FormView() }
        case .none: EmptyView()
        }
    }

    // MARK: Questions

    private func cardTop(_ q: Question) -> CGFloat {
        if model.wide { return max(48, min(model.openTop + row - 2, size.height - card - 16)) }   // under the open version's name
        if model.panel != nil { return 44 + row - 2 }
        return 44 + (model.places[q.row].map { $0.y + $0.height } ?? row) - scrolled - 2
    }
    private func questionCard(_ q: Question) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001).onTapGesture { model.answer(false) }
            CardView(question: q, width: q.details.isEmpty ? 256 : 336)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { card = $0 }
                .offset(x: (model.wide ? MainWindow.listWidth : 0) + Edge.text - 15, y: cardTop(q))
        }
    }
}

struct CardView: View {
    @EnvironmentObject var model: Model
    let question: Question, width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(question.text).font(.small).lineSpacing(3).foregroundStyle(Paint.text).fixedSize(horizontal: false, vertical: true)
            ForEach(question.details, id: \.label) { d in
                Text(d.label).font(.small).foregroundStyle(Paint.quiet).padding(.top, 10)
                Text(d.value).font(.system(size: 11, design: .monospaced)).foregroundStyle(Paint.text)
                    .lineLimit(8).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            }
            HStack(spacing: 16) {
                Spacer()
                choice(question.cancel, false, Paint.quiet, .small)
                choice(question.go, true, question.calm ? Paint.text : Paint.error, .strong)
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 8)
        .frame(width: width, alignment: .leading)
        .background(Paint.raised, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Paint.line))
        .shadow(color: .black.opacity(0.2), radius: 14, y: 8)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
    }

    private func choice(_ text: String, _ yes: Bool, _ color: Ink, _ font: Font) -> some View {
        TextButton(text, color: color, font: font) { model.answer(yes) }
            .overlay {
                if model.questionGo == yes, !question.inMenuBar {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Paint.focus.opacity(0.7), lineWidth: 1).padding(.horizontal, -5).padding(.vertical, 3)
                }
            }
    }
}

// MARK: - Info

struct InfoView: View {
    @EnvironmentObject var model: Model
    let row: Row

    private static func hasLog(_ r: Row, _ m: Model) -> Bool { r.tool.map { $0.kind == .server && !m.isOutside($0) } ?? false }
    static func height(_ r: Row, _ m: Model) -> CGFloat {
        hasLog(r, m) ? 416 : 40 + 22 * CGFloat(facts(r, m).count) + 12 + 40 + 12 + 36 + 6
    }

    /// The lines under the name. Those that take a moment to read keep their place while they load.
    private static func facts(_ r: Row, _ m: Model) -> [(String, String)] {
        var out: [(String, String)] = []
        if let v = m.version(r) {
            let d = m.detail[v.root]
            out.append(("Commit", d.map { "\($0.commit), \(m.moment($0.date))" } ?? String(v.commit.prefix(7))))
            out.append(("Changes", d.map { $0.changed == 0 ? "None" : "\($0.changed) file\($0.changed == 1 ? "" : "s") not committed" } ?? ""))
        }
        if let began = m.started(r) {
            let elsewhere = r.stray != nil || r.tool.map(m.isOutside) == true
            out.append(("Running", "Since \(m.moment(began))" + (m.isOlder(r) ? ", before the latest code" : elsewhere ? ", started elsewhere" : "")))
        }
        out.append(r.tool?.kind == .link ? ("Address", r.tool?.url ?? "") : ("Folder", tilde(r.dir)))
        if let memory = r.stray?.memory ?? r.tool.map({ UInt64(m.status($0).memory) }), memory > 0 {
            out.append(("Memory", ByteCountFormatter.string(fromByteCount: Int64(memory), countStyle: .memory)))
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RowHeader(icon: model.icon(row), shade: (row.tool ?? row.parent)?.shade, tone: model.tone(row), title: row.name,
                      version: row.isVersion ? row.label : model.branch(row), status: model.says(row).isEmpty ? "Not running" : model.says(row),
                      color: row.tool.map(model.isFailed) == true ? Paint.error : Paint.quiet)
            ForEach(InfoView.facts(row, model), id: \.0) { label, value in
                HStack(spacing: 0) {
                    Text(label).frame(width: 72, alignment: .leading)
                    Text(value).lineLimit(1).truncationMode(label == "Folder" ? .head : .tail).textSelection(.enabled)
                }
                .font(.small).foregroundStyle(Paint.quiet).frame(height: 22)
                .accessibilityElement(children: .combine)
            }
            .padding(.leading, Edge.text).padding(.trailing, Edge.side)
            output.padding(.leading, Edge.text).padding(.trailing, Edge.side).padding(.vertical, 12)
            HStack(spacing: 14) {
                actions
                if let t = row.tool, !model.versionMenu(t).isEmpty { TextMenu(text: "Versions") { model.versionMenu(t) } }
                TextMenu(text: "More") { model.menu(row, more: true) }
                Spacer()
                TextButton("Close") { model.closePanel() }
            }
            .padding(.horizontal, Edge.side).frame(height: 36).padding(.bottom, 6)
        }
        .frame(height: InfoView.height(row, model), alignment: .top)
        .task(id: row.id) {
            while !Task.isCancelled { await model.readDetail(row); try? await Task.sleep(for: .seconds(5)) }
        }
    }

    @ViewBuilder private var output: some View {
        if let t = row.tool, InfoView.hasLog(row, model) { LogView(id: t.id) } else {
            Text(row.stray != nil || row.tool.map(model.isOutside) == true ? "Started elsewhere, so its output isn’t recorded."
                 : row.tool?.kind == .script ? "This runs in a Terminal window, so its output appears there." : "")
                .font(.small).foregroundStyle(Paint.quiet).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private var actions: some View {
        let list = model.words(row).filter { ![.info, .hide, .unhide, .restart].contains($0.act) }
        ForEach(list, id: \.act) { w in
            TextButton(w.text, color: w.act == .stop ? Paint.quiet : Paint.text, font: w.act == .stop ? .small : .strong) { model.act(w.act, row) }
        }
        if row.tool.map({ $0.kind == .server && model.isUp($0) }) ?? row.isVersion, model.pending[row.id] == nil { TextButton("Restart") { model.restart(row) } }
        if let t = row.tool, model.isFailed(t), model.status(t).holder == nil {
            TextButton("Fix with Claude", color: Paint.text, font: .strong) { model.fixWithClaude(t) }
        }
    }
}

struct RowHeader: View {
    var icon: AppIcon?
    let shade: Int?, tone: Tile.Tone, title: String
    var version: String?
    let status: String, color: Ink
    var body: some View {
        HStack(spacing: 12) {
            Tile(icon: icon, shade: shade, tone: tone)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.name).foregroundStyle(Paint.text).lineLimit(1).layoutPriority(1)
                if let version { Text(version).font(.small).foregroundStyle(Paint.quiet).lineLimit(1) }
                Spacer(minLength: 6)
                Text(status).font(.small).foregroundStyle(color).lineLimit(1).fixedSize()
            }
        }
        .padding(.horizontal, Edge.side).frame(height: 40)
    }
}

struct LogView: View {
    let id: String
    var behind = Paint.paper, top: CGFloat = 0
    @State private var text: String
    @State private var atEnd = true
    @State private var position = ScrollPosition(edge: .bottom)

    init(id: String, behind: Color = Paint.paper, top: CGFloat = 0) { self.id = id; self.behind = behind; self.top = top; _text = State(initialValue: Store.tail(id)) }

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "No output yet." : text.trimmingCharacters(in: .newlines))
                .font(.system(size: 11, design: .monospaced)).lineSpacing(3).foregroundStyle(Paint.text)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading).padding(.top, top).padding(.bottom, top)
        }
        .scrollIndicators(.never)
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.containerSize.height >= $0.contentSize.height - 4 } action: { _, end in atEnd = end }
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) {
            if !atEnd { TextButton("Latest", color: Paint.text, font: .strong) { position.scrollTo(edge: .bottom) }.padding(.leading, 8).background(behind) }
        }
        .task(id: id) {
            while !Task.isCancelled {
                let id = id, new = await Task.detached { Store.tail(id) }.value
                if new != text { let follow = atEnd; text = new; if follow { position.scrollTo(edge: .bottom) } }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

// MARK: - Adding and editing

struct FormView: View {
    @EnvironmentObject var model: Model
    var wide = false    // on the page beside the list, where Cancel and Save sit beside the title

    private static func extras(_ d: Draft?) -> [Suggestion] {
        guard let d, d.isNew, d.tool.kind != .link else { return [] }
        return Array(d.found.filter { $0.command != d.tool.command }.prefix(3))
    }
    static func height(_ d: Draft?) -> CGFloat {
        let lines: CGFloat = (d?.tool.kind == .link ? 4 : d?.tool.kind == .script ? 5 : 8) + (d?.icon == nil ? 1 : 0)
        return 40 + 34 * lines + 22 * CGFloat(extras(d).count) + 54
    }

    var body: some View {
        let d = model.draft ?? Draft(tool: Tool(id: "", name: ""), isNew: true, port: "")
        let t = d.tool, up = model.tool(t.id).map { model.isUp($0) } ?? false
        VStack(alignment: .leading, spacing: 0) {
            if wide {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(d.isNew ? "" : model.tool(t.id)?.name ?? t.name).font(.version).foregroundStyle(Paint.quiet).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, Edge.text).padding(.trailing, Edge.side).frame(height: 44)
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(d.isNew ? "Add an app" : "Edit").font(.system(size: 20, weight: .semibold)).tracking(-0.1).foregroundStyle(Paint.text)
                    Spacer(minLength: 0)
                    ends(d)
                }
                .padding(.top, 5).frame(height: 40, alignment: .top).padding(.leading, Edge.text).padding(.trailing, Edge.side)
                .overlay(alignment: .topLeading) { Tile(icon: d.icon, shade: t.shade, tone: .running).offset(x: Edge.side, y: 11) }
                .padding(.bottom, 4)
            } else { RowHeader(icon: d.icon, shade: t.shade, tone: .running, title: d.isNew ? "Add an app" : "Edit \(model.tool(t.id)?.name ?? t.name)", status: "", color: Paint.quiet) }
            line("Type") {
                ForEach([(Kind.server, "App"), (.script, "Script"), (.link, "Link")], id: \.1) { k, name in
                    Button { model.draft?.tool.kind = k } label: {
                        Text(name).foregroundStyle(t.kind == k ? Paint.text : Paint.quiet).underline(t.kind == k).frame(minHeight: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(t.kind == k ? .isSelected : [])
                }
            }
            if t.kind != .link {
                line("Folder") {
                    Text(t.dir == "~" ? "None chosen" : t.dir).foregroundStyle(Paint.text).lineLimit(1).truncationMode(.middle)
                    TextButton("Choose…") { model.chooseFolder() }
                }
            }
            line("Name") { field("Name", get: t.name) { model.draft?.tool.name = $0 } }
            if t.kind != .link {
                line("Command") { field("Command", get: t.command) { model.draft?.tool.command = $0 } }
                ForEach(FormView.extras(d), id: \.self) { s in
                    TextButton(s.command) {
                        model.draft?.tool.command = s.command; model.draft?.tool.kind = s.kind; model.draft?.port = s.port.map(String.init) ?? ""
                    }
                    .frame(height: 22).padding(.leading, Edge.text + 84)
                }
            }
            if t.kind == .server {
                line("Port") {
                    field("Port", get: d.port, bad: d.portError != nil) { model.draft?.port = $0 }
                    if let e = d.portError { Text(e).foregroundStyle(Paint.error).fixedSize() }
                }
            }
            if t.kind != .script {
                line("Address") {
                    field("Address", get: t.url ?? "", hint: t.kind == .link ? "https:// or a file" : "Uses localhost and the port") { model.draft?.tool.url = $0.isEmpty ? nil : $0 }
                }
            }
            if t.kind == .server {
                line("When ready") {
                    Toggle("Open in the browser", isOn: Binding(get: { t.openWhenReady ?? true }, set: { model.draft?.tool.openWhenReady = $0 ? nil : false }))
                        .toggleStyle(.checkbox).foregroundStyle(Paint.text)
                }
            }
            line("Icon") {
                if d.icon == nil { Text("None").foregroundStyle(Paint.text) } else { Tile(icon: d.icon, shade: nil, tone: .running) }
                TextButton("Choose…") { model.chooseIcon() }
                if d.icon != nil { TextButton("Use a colour") { model.setIcon("none") } }
                else if t.icon == "none" { TextButton("Look for one") { model.setIcon(nil) } }
            }
            if d.icon == nil { line("Colour") {
                HStack(spacing: 0) {
                    ForEach(0..<10, id: \.self) { n in
                        Button { model.draft?.tool.color = n } label: {
                            RoundedRectangle(cornerRadius: 3).fill(Paint.marks[n]).frame(width: 12, height: 12)
                                .overlay { if t.shade == n { RoundedRectangle(cornerRadius: 6).strokeBorder(Paint.text, lineWidth: 1.5).padding(-3.5) } }
                                .frame(width: 21, height: 21).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Colour \(n + 1)").accessibilityAddTraits(t.shade == n ? .isSelected : [])
                    }
                }
                .padding(.leading, -4.5)
            } }
            Spacer(minLength: 0)
            HStack(spacing: 14) {
                if !d.isNew { TextButton(up ? "Stop it to remove it" : "Remove") { if let old = model.tool(t.id) { model.remove(old) } }.disabled(up) }
                Spacer()
                if !wide { ends(d) }
            }
            .padding(.leading, wide ? Edge.text : Edge.side).padding(.trailing, Edge.side).frame(height: wide ? 30 : 36).padding(.bottom, wide ? 10 : 6)
        }
        .font(.small)
        .frame(height: wide ? nil : FormView.height(model.draft), alignment: .top)
        .frame(maxHeight: wide ? .infinity : nil, alignment: .top)
    }

    @ViewBuilder private func ends(_ d: Draft) -> some View {
        TextButton("Cancel") { model.closePanel() }
        TextButton(d.isNew ? "Add" : "Save", color: Paint.text, font: .strong) { model.save() }.disabled(!d.valid).opacity(d.valid ? 1 : 0.5)
    }

    private func line<V: View>(_ label: String, @ViewBuilder _ content: () -> V) -> some View {
        HStack(spacing: 0) {
            Text(label).foregroundStyle(Paint.quiet).frame(width: 84, alignment: .leading)
            HStack(spacing: 14) { content() }
            Spacer(minLength: 0)
        }
        .padding(.leading, Edge.text).padding(.trailing, Edge.side).frame(height: 34)
    }

    private func field(_ label: String, get: String, hint: String = "", bad: Bool = false, set: @escaping (String) -> Void) -> some View {
        TextField(label, text: Binding(get: { get }, set: set), prompt: Text(hint).foregroundColor(Paint.quiet.window.opacity(0.75)))
            .textFieldStyle(.plain).foregroundColor(Paint.text.window).labelsHidden().frame(maxWidth: .infinity, minHeight: 24)
            .overlay(alignment: .bottom) { (bad ? Paint.error.window : Paint.line).frame(height: 1) }
            .accessibilityLabel(label)
    }
}

// MARK: - The menu bar list

struct MenuView: View {
    static let width: CGFloat = 320
    @EnvironmentObject var model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var pointer: CGFloat?
    @State private var scrolled: CGFloat = 0
    @State private var card: CGFloat = 0
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        let rows = model.menuRows, laid = Rhythm.menu.lay(rows), tall = min(max(34, laid.total), 414)
        let q = model.question.flatMap { $0.inMenuBar ? $0 : nil }
        let asked = rows.firstIndex { $0.id == q?.row }
        let n = model.notice.flatMap { $0.inMenuBar ? $0 : nil }
        let foot = 11 + PanelButton.height * (n != nil || !model.offer.isEmpty || model.canStopAll ? 2 : 1) + 6   // the line, the actions and the last margin
        let top: CGFloat = q == nil ? 0 : 38 + (asked.map { laid.tops[$0] } ?? 0) - scrolled
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 0) {
                        if rows.isEmpty { Text("No apps yet").font(.small).foregroundStyle(Paint.quiet).padding(.leading, Edge.menuText).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading) }
                        ForEach(rows) { r in line(r, rows, laid.tops) }
                    }
                    .animation(Model.curve(0.32), value: rows.map(\.id))
                    .contentShape(Rectangle())
                    .onContinuousHover(coordinateSpace: .local) { phase in
                        model.pointerMoved()
                        if case .active(let p) = phase { pointer = p.y } else { pointer = nil }
                    }
                }
                .scrollIndicators(.never).scrollPosition($position).scrollDisabled(laid.total <= 414)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in scrolled = y }
                .frame(height: tall).padding(.top, 6)
                Rectangle().fill(Color.primary.opacity(0.2)).frame(height: 1).padding(.horizontal, Edge.menuSide).padding(.vertical, 5)
                if let n {
                    HStack(spacing: 14) {
                        Text(n.text).font(.small).foregroundStyle(Paint.quiet).lineLimit(2).minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                        if let a = n.action { TextButton(a, color: Paint.text, font: .strong) { model.answerNotice() } }
                    }
                    .padding(.horizontal, Edge.menuSide).frame(height: PanelButton.height)
                } else if !model.offer.isEmpty {
                    HStack(spacing: 14) {
                        Text("\(model.offer.count) \(model.offer.count == 1 ? "was" : "were") running before").font(.small).foregroundStyle(Paint.quiet).lineLimit(1)
                        Spacer(minLength: 0)
                        TextButton("Not now") { model.dismissOffer() }
                        TextButton("Start again", color: Paint.text, font: .strong) { model.startOffered() }
                    }
                    .padding(.horizontal, Edge.menuSide).frame(height: PanelButton.height)
                } else if model.canStopAll { PanelButton(text: "Stop all") { model.stopAll() } }
                PanelButton(text: "Open Satsuma") { MainWindow.shared.show() }
            }
            if let q {
                Color.black.opacity(0.001).onTapGesture { model.answer(false) }
                CardView(question: q, width: 270).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { card = $0 }.offset(x: Edge.menuText - 18, y: top)
            }
        }
        .frame(width: MenuView.width, height: max(6 + tall + foot, q == nil ? 0 : top + card + 14), alignment: .top)
        .environment(\.inPanel, true)   // no background here, so the system's own shows
        .onAppear { model.closeMenu = { dismiss() } }
        .onContinuousHover { _ in model.pointerMoved() }
        .onChange(of: model.toTop) { withAnimation(model.moveTime > 0 ? Model.curve(0.32) : nil) { position.scrollTo(edge: .top) } }
        .onDisappear { if model.question?.inMenuBar == true { model.question = nil } }
    }

    private func line(_ r: Row, _ rows: [Row], _ tops: [CGFloat]) -> some View {
        let next = rows.firstIndex { $0.id == r.id }.map { $0 + 1 } ?? rows.count
        let last = r.isVersion && (next == rows.count || !rows[next].isVersion)
        return RowView(row: r, inMenuBar: true, hovered: hovered(rows, tops) == r.id).padding(.bottom, last ? Rhythm.menu.gap : 0)
    }

    private func hovered(_ rows: [Row], _ tops: [CGFloat]) -> String? {
        guard !model.still, model.question == nil, let pointer else { return nil }
        return zip(rows, tops).first { r, y in pointer >= y && pointer < y + (r.isVersion ? Rhythm.menu.version : Rhythm.menu.app) }?.0.id
    }
}
