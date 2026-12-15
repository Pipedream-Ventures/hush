import AppKit
import ServiceManagement
import SwiftUI

@main
struct HushApp: App {
    @StateObject private var monitor: AudioMonitor
    private let server: RemoteServer
    private let peers: [Peer]

    init() {
        let monitor = AudioMonitor()
        _monitor = StateObject(wrappedValue: monitor)
        server = RemoteServer(monitor: monitor)
        // defaults write fyi.hush peers -array seths-mac-studio
        peers = (UserDefaults.standard.stringArray(forKey: "peers") ?? []).map(Peer.init)
        try? SMAppService.mainApp.register()  // launch at login
        // `open Hush.app --args --open-menu` pops the menu, for screenshots.
        if CommandLine.arguments.contains("--open-menu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let button = NSApp.windows.lazy.compactMap { $0.contentView?.firstSubview(of: NSStatusBarButton.self) }.first
                button?.performClick(nil)
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(monitor: monitor, peers: peers)
        } label: {
            Image(systemName: monitor.isPlaying ? "speaker.wave.2.fill" : "speaker")
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuView: View {
    @ObservedObject var monitor: AudioMonitor
    let peers: [Peer]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Section(title: Host.current().localizedName ?? "This Mac") {
                SourceList(
                    sources: monitor.sources,
                    toggle: monitor.toggle,
                    kill: monitor.killHelpers,
                    silence: monitor.silenceAgents,
                    unmuteAll: monitor.unmuteAll
                )
                if let error = monitor.muteError {
                    Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(peers) { PeerSection(peer: $0) }
            Divider()
            Button("Quit Hush") { NSApp.terminate(nil) }
                .buttonStyle(.plain).foregroundStyle(.secondary).font(.callout)
        }
        .padding(12)
        .frame(width: 320)
    }
}

struct PeerSection: View {
    @ObservedObject var peer: Peer

    var body: some View {
        Divider()
        Section(title: peer.displayName) {
            if peer.reachable {
                SourceList(
                    sources: peer.sources,
                    toggle: { peer.action("toggle", $0) },
                    kill: { peer.action("kill", $0) },
                    silence: { peer.action("silence") },
                    unmuteAll: { peer.action("unmute") }
                )
            } else {
                Text("Not reachable").font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

private struct Section<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            content
        }
    }
}

struct SourceList: View {
    let sources: [Source]
    let toggle: (String) -> Void
    let kill: (String) -> Void
    let silence: () -> Void
    let unmuteAll: () -> Void

    var body: some View {
        if sources.isEmpty {
            Text("Nothing playing").font(.callout).foregroundStyle(.secondary)
        } else {
            ForEach(sources) { SourceRow(source: $0, toggle: toggle, kill: kill) }
            HStack {
                Button("Silence agents", action: silence)
                    .help("Mute everything playing except music and call apps")
                if sources.contains(where: \.isMuted) {
                    Button("Unmute all", action: unmuteAll)
                }
            }
            .controlSize(.small)
            .padding(.top, 2)
        }
    }
}

struct SourceRow: View {
    let source: Source
    let toggle: (String) -> Void
    let kill: (String) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: icon).resizable().frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(source.name).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if !source.helpers.isEmpty {
                Button { kill(source.id) } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.borderless)
                    .help("Kill " + source.helpers.map(\.name).joined(separator: ", "))
            }
            Button { toggle(source.id) } label: {
                Image(systemName: source.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(source.isMuted ? Color.secondary : Color.accentColor)
                    .frame(width: 20)
            }
            .buttonStyle(.borderless)
            .help(source.isMuted ? "Unmute" : "Mute")
        }
    }

    private var subtitle: String {
        var names: [String] = []
        for helper in source.helpers where !names.contains(helper.name) { names.append(helper.name) }
        if source.isMuted { return (["Muted"] + names).joined(separator: " · ") }
        return names.isEmpty ? "Playing" : names.joined(separator: ", ")
    }

    private var icon: NSImage {
        if let path = source.appPath, FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        if let id = source.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .unixExecutable)
    }
}

private extension NSView {
    func firstSubview<T: NSView>(of type: T.Type) -> T? {
        if let match = self as? T { return match }
        return subviews.lazy.compactMap { $0.firstSubview(of: type) }.first
    }
}
