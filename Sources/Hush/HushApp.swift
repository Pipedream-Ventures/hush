import AppKit
import Combine
import ServiceManagement
import SwiftUI

/// The menu bar app: a status item that opens a glass panel sized to its content.
@MainActor
enum HushApp {
    private static var delegate: AppDelegate?

    static func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var monitor: AudioMonitor!
    private var server: RemoteServer!
    private var status: StatusController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitor = AudioMonitor()
        // defaults write fyi.hush peers -array mac-studio
        let peers = (UserDefaults.standard.stringArray(forKey: "peers") ?? []).map(Peer.init)
        status = StatusController(monitor: monitor, peers: peers)
        server = RemoteServer(monitor: monitor, onOpen: { [weak status] in status?.open() },
                              onStatusBarChange: { [weak status] in status?.setVisible($0) })
        try? SMAppService.mainApp.register()  // launch at login

        // `open Hush.app --args --open-menu [--capture file.png]` pops the menu, for screenshots.
        let args = CommandLine.arguments
        if args.contains("--open-menu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [status] in
                status?.open()
                if let i = args.firstIndex(of: "--capture"), i + 1 < args.count {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { status?.capture(to: args[i + 1]) }
                }
            }
        }
    }
}

// MARK: - Status item and panel

private final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class StatusController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel = MenuPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 200),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private var hosting: NSHostingView<AnyView>!
    private var monitors: [Any] = []
    private var isOpen: Bool { !monitors.isEmpty }
    private var glyphUpdates: AnyCancellable?

    init(monitor: AudioMonitor, peers: [Peer]) {
        super.init()
        let root = MenuView(monitor: monitor, peers: peers)
            .fixedSize()
            .background(GeometryReader { Color.clear.preference(key: SizeKey.self, value: $0.size) })
            .onPreferenceChange(SizeKey.self) { [weak self] size in
                MainActor.assumeIsolated { self?.resize(to: size) }
            }
        hosting = NSHostingView(rootView: AnyView(root))
        hosting.sizingOptions = [.intrinsicContentSize]

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.contentView = Self.backdrop(around: hosting)

        if let button = item.button {
            button.target = self
            button.action = #selector(toggle)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.toolTip = "Hush"
        }
        item.isVisible = UserDefaults.standard.object(forKey: "statusBar") as? Bool ?? true
        glyphUpdates = monitor.$sources.sink { [weak self] sources in
            let state: Glyph.State = sources.contains { $0.isPlaying && !$0.isMuted } ? .playing
                : sources.contains(where: \.isMuted) ? .hushed : .quiet
            self?.item.button?.image = Glyph.image(state)
        }
    }

    /// The SwiftUI backdrop fills the panel; the layer gives it a clean continuous corner.
    private static func backdrop(around content: NSView) -> NSView {
        content.wantsLayer = true
        content.layer?.cornerRadius = MenuView.corner
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        return content
    }

    func setVisible(_ visible: Bool) {
        UserDefaults.standard.set(visible, forKey: "statusBar")
        if !visible && isOpen { close() }
        item.isVisible = visible
    }

    @objc private func toggle() {
        isOpen ? close() : open()
    }

    /// The status icon's frame and screen, or nil when it's turned off or macOS has no room for it.
    private var iconAnchor: (frame: NSRect, screen: NSScreen)? {
        guard item.isVisible, let button = item.button, let window = button.window else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        // Inside the menu bar strip of some screen, not parked off to the side.
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) }),
              frame.midY >= screen.visibleFrame.maxY - 1 else { return nil }
        return (frame, screen)
    }

    /// Opens under the status icon, or in the top right corner of the active screen without one.
    func open() {
        guard !isOpen else { panel.makeKeyAndOrderFront(nil); return }
        let icon = iconAnchor
        guard let screen = (icon?.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.intrinsicContentSize
        let x = min(max((icon?.frame.midX ?? screen.maxX) - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        panel.setFrame(NSRect(x: x, y: (icon?.frame.minY ?? screen.maxY) - 6 - size.height, width: size.width, height: size.height), display: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
        if icon != nil { item.button?.highlight(true) }

        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }  // Escape
            MainActor.assumeIsolated { self?.close() }
            return nil
        } as Any)
    }

    func close() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        item.button?.highlight(false)
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.1; panel.animator().alphaValue = 0 }) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isOpen else { return }  // reopened during the fade
                self.panel.orderOut(nil)
            }
        }
    }

    /// Keep the top edge pinned under the menu bar as rows come and go.
    private func resize(to size: CGSize) {
        guard size.width > 0, size.height > 0, panel.frame.size != size else { return }
        var frame = panel.frame
        frame.origin.y = frame.maxY - size.height
        frame.size = size
        panel.setFrame(frame, display: true, animate: false)
        panel.invalidateShadow()
    }

    /// Writes the open panel to a PNG. An app may capture its own windows without Screen Recording access.
    func capture(to path: String) {
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let create = unsafeBitCast(symbol, to: CreateImage.self)
        // kCGWindowListOptionIncludingWindow, kCGWindowImageBestResolution
        guard let image = create(.null, 1 << 3, UInt32(panel.windowNumber), 1 << 3)?.takeRetainedValue() else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        // Also the panel with what's behind it, from the top of the screen.
        guard let screen = panel.screen else { return }
        let frame = panel.frame.insetBy(dx: -40, dy: -24)
        let top = screen.frame.maxY
        let area = CGRect(x: frame.minX, y: 0, width: frame.width, height: top - frame.minY)
        // kCGWindowListOptionOnScreenBelowWindow | IncludingWindow
        guard let context = create(area, 1 << 2 | 1 << 3, UInt32(panel.windowNumber), 1 << 3)?.takeRetainedValue() else { return }
        let contextPath = (path as NSString).deletingPathExtension + "-context.png"
        try? NSBitmapImageRep(cgImage: context).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: contextPath))
    }
}

private struct SizeKey: PreferenceKey {
    static var defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

// MARK: - Menu bar glyph

/// The Hush key as a template image: an outlined key with bars when something is audible, a solid
/// key when you've hushed it, and an empty key with one dot when it's quiet.
enum Glyph {
    enum State { case playing, hushed, quiet }

    static func image(_ state: State) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let key = NSRect(x: 2, y: 2, width: 14, height: 14)
            let outline = NSBezierPath(roundedRect: key.insetBy(dx: 0.75, dy: 0.75), xRadius: 4, yRadius: 4)
            NSColor.black.set()
            let marks: [CGFloat] = switch state {
            case .playing: [4, 7, 5]
            case .hushed: [1.8, 1.8, 1.8]
            case .quiet: [1.8]
            }
            if state == .hushed {
                NSBezierPath(roundedRect: key, xRadius: 4.5, yRadius: 4.5).fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
            } else {
                outline.lineWidth = 1.5
                outline.stroke()
            }
            let width: CGFloat = 1.8, gap: CGFloat = 1.4
            let total = CGFloat(marks.count) * width + CGFloat(marks.count - 1) * gap
            var x = key.midX - total / 2
            for height in marks {
                let bar = NSRect(x: x, y: key.midY - height / 2, width: width, height: height)
                NSBezierPath(roundedRect: bar, xRadius: width / 2, yRadius: width / 2).fill()
                x += width + gap
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = switch state {
        case .playing: "Hush, something is playing"
        case .hushed: "Hush, muted"
        case .quiet: "Hush, nothing playing"
        }
        return image
    }
}

// MARK: - Menu

struct Actions {
    let toggle: (String) -> Void
    let kill: (String) -> Void
    let silence: () -> Void
    let unmuteAll: () -> Void
}

struct MenuView: View {
    @ObservedObject var monitor: AudioMonitor
    let peers: [Peer]
    /// `--demo` shows sample data, for screenshots without your own machines and apps in them.
    var demo = CommandLine.arguments.contains("--demo")

    var body: some View {
        let sources = demo ? Demo.local : monitor.sources
        VStack(alignment: .leading, spacing: 0) {
            MacSection(
                name: demo ? "MacBook Pro" : Device.local.name,
                symbol: (demo ? Device.Kind.laptop : Device.local.kind).symbol,
                online: peers.isEmpty && !demo ? nil : true,
                sources: sources,
                actions: Actions(toggle: monitor.toggle, kill: monitor.killHelpers,
                                 silence: monitor.silenceAgents, unmuteAll: monitor.unmuteAll)
            )
            if let error = monitor.muteError { PermissionNotice(message: error) }
            if demo {
                Hairline()
                MacSection(name: "Mac Studio", symbol: Device.Kind.studio.symbol, online: true, sources: Demo.peer,
                           actions: Actions(toggle: { _ in }, kill: { _ in }, silence: {}, unmuteAll: {}))
            } else {
                ForEach(peers) { PeerSection(peer: $0) }
            }
            Hairline()
            MenuItem(title: "Quit Hush", shortcut: "⌘Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        }
        .padding(6)
        .frame(width: 360)
        .background(Backdrop(audible: sources.contains { $0.isPlaying && !$0.isMuted }))
        .overlay(RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
        .environment(\.colorScheme, .dark)
        .tint(Brand.accent)
    }

    static let corner: CGFloat = 16
}

private enum Demo {
    static func app(_ id: String, _ name: String, muted: Bool = false, helpers: [String] = []) -> Source {
        Source(id: id, name: name, bundleID: id, appPath: nil, isPlaying: true, isMuted: muted,
               helpers: helpers.enumerated().map { Helper(pid: Int32($0.offset), name: $0.element) })
    }

    static let local = [
        app("com.apple.Music", "Music"),
        app("com.google.Chrome", "Google Chrome", helpers: ["Google Chrome Helper"]),
        app("com.apple.Safari", "Safari", muted: true, helpers: ["com.apple.WebKit.GPU"]),
    ]
    static let peer = [
        Source(id: "sim:com.example.weather", name: "Weather", bundleID: "com.apple.iphonesimulator", appPath: nil,
               isPlaying: true, isMuted: true, helpers: [Helper(pid: 1, name: "Weather")]),
    ]
}

struct PeerSection: View {
    @ObservedObject var peer: Peer

    var body: some View {
        Hairline()
        MacSection(
            name: peer.displayName,
            symbol: peer.kind.symbol,
            online: peer.reachable,
            sources: peer.reachable ? peer.sources : nil,
            actions: Actions(toggle: { peer.action("toggle", $0) }, kill: { peer.action("kill", $0) },
                             silence: { peer.action("silence") }, unmuteAll: { peer.action("unmute") })
        )
    }
}

/// One Mac: a header with its name and actions, then what it's playing. `sources` is nil when unreachable.
private struct MacSection: View {
    let name: String
    let symbol: String
    let online: Bool?
    let sources: [Source]?
    let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                if let online {
                    Circle()
                        .fill(online ? Color.green : Color.secondary.opacity(0.5))
                        .frame(width: 5, height: 5)
                        .help(online ? "Online" : "Offline")
                }
                Spacer(minLength: 8)
                if let sources, !sources.isEmpty {
                    if sources.contains(where: { $0.isMuted || $0.muteState != nil }) {
                        HeaderAction(title: "Unmute", symbol: "speaker.wave.2", action: actions.unmuteAll)
                            .help("Unmute everything on this Mac")
                    }
                    if sources.contains(where: { $0.isPlaying && !$0.isMuted }) {
                        HeaderAction(title: "Silence", symbol: "moon.zzz", action: actions.silence)
                            .help("Mute everything playing except music and call apps")
                    }
                }
            }
            .frame(height: 22)
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .padding(.top, 4)
            .padding(.bottom, 2)

            if let sources {
                if sources.isEmpty {
                    QuietRow(symbol: "speaker.zzz", text: "Nothing playing")
                } else {
                    ForEach(sources) { SourceRow(source: $0, actions: actions) }
                }
            } else {
                QuietRow(symbol: "wifi.slash", text: "Hush isn't reachable on this Mac")
            }
        }
    }
}

private struct SourceRow: View {
    let source: Source
    let actions: Actions
    @State private var hovering = false

    private var audible: Bool { source.isPlaying && !source.isMuted }

    var body: some View {
        HStack(spacing: 10) {
            AppIcon(source: source)
                .frame(width: 28, height: 28)
                .saturation(source.isMuted ? 0 : 1)
                .opacity(source.isMuted ? 0.6 : 1)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(source.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(source.isMuted ? .secondary : .primary)
                        .lineLimit(1)
                    if audible { LevelMeter() }
                }
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(source.muteError ?? "")
            }
            Spacer(minLength: 6)
            if hovering && !source.helpers.isEmpty {
                RoundIconButton(symbol: "xmark", help: "Quit " + helperNames.joined(separator: ", ")) {
                    actions.kill(source.id)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
            MuteToggle(muted: source.isMuted, pending: source.muteState == .pending) { actions.toggle(source.id) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(hovering ? 0.06 : 0)))
        .contentShape(Rectangle())
        .onTapGesture { actions.toggle(source.id) }
        .onHover { hover in withAnimation(.easeOut(duration: 0.12)) { hovering = hover } }
    }

    private var helperNames: [String] {
        var names: [String] = []
        for helper in source.helpers where !names.contains(helper.name) { names.append(helper.name) }
        return names
    }

    /// State first, then the raw process names as quiet detail, else where it comes from.
    private var subtitle: String {
        var parts: [String] = []
        if source.isMuted { parts.append("Muted") }
        if source.muteState == .pending { parts.append("Muting…") }
        if source.muteState == .failed { parts.append("Couldn't mute") }
        let helpers = helperNames.filter { $0 != source.name }
        if source.id.hasPrefix("sim:") && !(source.isMuted && !helpers.isEmpty) { parts.append("Simulator") }
        parts += helpers
        return parts.isEmpty ? "Playing" : parts.joined(separator: " · ")
    }
}

private struct AppIcon: View {
    let source: Source

    var body: some View {
        if let ios = iOSIcon {
            // iOS icons are square; round them like the Home Screen does.
            Image(nsImage: ios).resizable().interpolation(.high)
                .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                .padding(1.5)
        } else if let icon {
            Image(nsImage: icon).resizable().interpolation(.high)
        } else {
            // No app bundle to borrow an icon from: a quiet tile with a symbol instead.
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.08))
                .overlay(Image(systemName: source.id.hasPrefix("sim:") ? "iphone" : "waveform")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary))
                .padding(2)
        }
    }

    /// The largest primary icon PNG inside a Simulator app's bundle.
    private var iOSIcon: NSImage? {
        guard source.id.hasPrefix("sim:"), let path = source.appPath,
              let info = Bundle(path: path)?.infoDictionary,
              let primary = (info["CFBundleIcons"] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any],
              let name = (primary["CFBundleIconFiles"] as? [String])?.last,
              let files = try? FileManager.default.contentsOfDirectory(atPath: path)
        else { return nil }
        let candidates = files.filter { $0.hasPrefix(name) && $0.hasSuffix(".png") }
        let largest = candidates.max { size(of: $0, in: path) < size(of: $1, in: path) }
        return largest.flatMap { NSImage(contentsOfFile: path + "/" + $0) }
    }

    private func size(of file: String, in directory: String) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: directory + "/" + file))?[.size] as? Int) ?? 0
    }

    private var icon: NSImage? {
        if !source.id.hasPrefix("sim:"), let path = source.appPath, FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        if let id = source.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return nil
    }
}

/// A small live meter next to anything audible.
private struct LevelMeter: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 1.5) {
                ForEach(0..<3) { i in
                    let wave = abs(sin(t * (5.1 + Double(i) * 1.7) + Double(i) * 1.3)) * 0.6
                        + abs(sin(t * (2.3 + Double(i) * 0.9))) * 0.4
                    Capsule()
                        .fill(Brand.accent)
                        .frame(width: 2, height: 3 + 6 * wave)
                }
            }
            .frame(height: 9)
        }
        .accessibilityHidden(true)
    }
}

private struct MuteToggle: View {
    let muted: Bool
    let pending: Bool
    let action: () -> Void
    @State private var hovering = false

    private var label: String { pending ? "Cancel mute" : muted ? "Unmute" : "Mute" }

    var body: some View {
        Button(action: action) {
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 11, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(muted ? Color.secondary : Color.white)
                .frame(width: 28, height: 28)
                .background(Circle().fill(muted ? Color.primary.opacity(hovering ? 0.14 : 0.08)
                                                : Brand.accent.opacity(hovering ? 0.85 : 1)))
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct RoundIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(hovering ? .primary : .secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.primary.opacity(hovering ? 0.12 : 0.06)))
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Quiet text action in a section header that picks up a soft capsule on hover.
private struct HeaderAction: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(hovering ? Color.primary : Color.secondary)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Capsule().fill(Color.primary.opacity(hovering ? 0.08 : 0)))
        }
        .buttonStyle(PressStyle())
        .onHover { hover in withAnimation(.easeOut(duration: 0.1)) { hovering = hover } }
    }
}

private struct QuietRow: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 28, height: 28)
            Text(text).font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }
}

private struct PermissionNotice: View {
    let message: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(message).fixedSize(horizontal: false, vertical: true)
                Button("Open Privacy Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
                }
                .buttonStyle(.link)
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}

private struct MenuItem: View {
    let title: String
    let shortcut: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(shortcut).foregroundStyle(.tertiary)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(hovering ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct Hairline: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
    }
}

private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
