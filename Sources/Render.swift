import SwiftUI
import AppKit

/// The app icon: three marks, two running and one closed.
struct IconView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous).fill(Color(nsColor: NSColor(srgbRed: 1, green: 0.996, blue: 0.969, alpha: 1)))
                .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous).strokeBorder(.black.opacity(0.08), lineWidth: 4))
                .frame(width: 824, height: 824)
            VStack(alignment: .leading, spacing: 76) {
                ForEach([(0, 128.0, 300.0), (1, 128.0, 380.0), (2, 64.0, 220.0)], id: \.0) { shade, side, length in
                    HStack(spacing: 60) {
                        RoundedRectangle(cornerRadius: side / 4).fill(Paint.marks[shade]).frame(width: side, height: side).frame(width: 128, height: 128)
                        Capsule().fill(Color(white: 0.12).opacity(shade == 2 ? 0.25 : 0.85)).frame(width: length, height: 34)
                    }
                }
            }
        }
        .frame(width: 1024, height: 1024)
    }
}

/// Draws to a PNG without opening a window: `--render <file> icon`, or `--render <file> hub|menu|wide light|dark [state [app]]`.
@MainActor func render(_ args: [String]) {
    _ = NSApplication.shared
    let kind = args.count > 2 ? args[2] : "hub", icon = kind == "icon"
    var size = NSSize(width: 1024, height: 1024)
    let view: AnyView
    if icon { view = AnyView(IconView()) } else {
        let model = Model(live: false), engine = Engine()
        _ = engine.scan(model.tools)
        usleep(400_000)
        model.scan = engine.scan(model.all)
        let app = args.count > 5 ? args[5] : "", t = model.tool(app)
        switch args.count > 4 ? args[4] : "" {
        case "hidden": model.showHidden = true
        case "cleaned": model.showCleaned = true
        case "both": model.showCleaned = true; model.showHidden = true
        case "search": model.query = app
        case "info" where kind != "wide": model.panel = .info(model.ordered.first { $0.id == app || $0.label == app }?.id ?? app)
        case "edit": if let t { model.edit(t) }
        case "form": if let t { model.edit(t); model.draft?.port = "87x"; model.save() }
        case "ask": if let r = model.ordered.first(where: { $0.id == app || $0.label == app }) { model.act(.main, r, inMenuBar: kind == "menu") }
        case "stop": if let r = model.ordered.first(where: { $0.id == app || $0.label == app }) { model.askStop(r, kind == "menu") }
        case "offer": model.offer = [Session.Up(id: "a"), Session.Up(id: "b"), Session.Up(id: "c")]
        case "older": if let r = model.ordered.first(where: { $0.id == app || $0.label == app }) { model.changed[r.id] = Date().timeIntervalSince1970 + 60; model.selected = r.id }
        case "error": model.tell("Port 8770 is still in use.", inMenuBar: true)
        case "select": model.selected = model.ordered.first { $0.id == app || $0.label == app }?.id
        default: break
        }
        if kind == "wide" {
            model.checkChoices()
            if let id = model.ordered.first(where: { $0.id == app || $0.label == app })?.id { model.setWide(true); model.select(id) } else {
                model.setWide(true)
                if let r = model.rows.first, let t = r.tool, let c = model.choices[t.id]?.first(where: { $0.name == app }) { model.open(root: c.version.root, of: t) }
            }
            model.folding = (ProcessInfo.processInfo.environment["SATSUMA_SIZE"].flatMap { Double($0.split(separator: "x")[0]) } ?? 900) < 720
            if args.count > 4, args[4] == "output" { model.showsOutput = true }
            if args.count > 4, args[4] == "edit" { if let t { model.edit(t) } }
        }
        model.arrange(animated: false)
        let s = ProcessInfo.processInfo.environment["SATSUMA_SIZE"]?.split(separator: "x").compactMap { Double($0) } ?? [900, 560]
        size = kind == "wide" ? NSSize(width: s[0], height: s[1]) : kind == "menu" ? NSSize(width: MenuView.width, height: 520) : NSSize(width: 400, height: 560)
        view = kind == "menu" ? AnyView(MenuView().environmentObject(model).frame(maxHeight: .infinity, alignment: .top))
            : AnyView(HubView().environmentObject(model).environment(\.controlActiveState, .key))
    }
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    if !icon { window.appearance = NSAppearance(named: args.count > 3 && args[3] == "dark" ? .darkAqua : .aqua) }
    window.isOpaque = false
    window.backgroundColor = .clear
    let host = NSHostingView(rootView: view)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(kind == "wide" ? 2 : 0.6))
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * (icon ? 1 : 2),
        pixelsHigh: Int(size.height) * (icon ? 1 : 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
    rep.size = size
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[1]))
}
