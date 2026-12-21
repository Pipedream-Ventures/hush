import Foundation

/// One binary: with no arguments it is the menu bar app, with a command it is the CLI.
@main
enum Entry {
    static func main() {
        // The app runs as .../MacOS/Hush; the CLI runs through the lowercase `hush` symlink.
        let invokedAs = (CommandLine.arguments[0] as NSString).lastPathComponent
        if invokedAs == "Hush" {
            MainActor.assumeIsolated { HushApp.run() }
        } else {
            exit(CLI.run(Array(CommandLine.arguments.dropFirst())))
        }
    }
}

enum CLI {
    static let usage = """
    hush: see what's playing audio and shut it up.

      hush                    What's playing
      hush <app>              Mute an app (name or id, partial match)
      hush mute <app>         Same
      hush unmute <app|all>   Unmute an app, or everything
      hush silence            Mute everything except music and call apps
      hush kill <app>         Kill the app's audio helper processes
      hush open               Open the menu
      hush statusbar on|off   Show or hide the menu bar icon (default: on)
      --host <name>              Talk to another Mac's Hush (e.g. mac-studio)
      --json                     Raw JSON
      -v, --version              Print version
    """

    static func run(_ input: [String]) -> Int32 {
        var args = input
        var host = "localhost"
        if let i = args.firstIndex(of: "--host"), i + 1 < args.count {
            host = args[i + 1]
            args.removeSubrange(i...(i + 1))
        }
        let json = args.contains("--json")
        args.removeAll { $0 == "--json" }
        let command = args.first ?? "ls"
        let target = args.dropFirst().joined(separator: " ")

        if ["-h", "--help", "help"].contains(command) { print(usage); return 0 }
        if ["-v", "--version", "version"].contains(command) {
            let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.1"
            print(v)
            return 0
        }
        if command == "statusbar" || command == "bar" {
            let state = target.lowercased()
            guard state == "on" || state == "off" else {
                let current = UserDefaults(suiteName: "fyi.hush")?.object(forKey: "statusBar") as? Bool ?? true
                print("Status bar icon is \(current ? "on" : "off"). Use: hush statusbar on|off")
                return 0
            }
            if host == "localhost" {
                UserDefaults(suiteName: "fyi.hush")?.set(state == "on", forKey: "statusBar")
            }
            _ = request(host, "POST", "statusbar/\(state)")
            print("Status bar icon \(state).")
            return 0
        }
        if command == "open" {
            guard host == "localhost" else { fail("hush open only works on this Mac."); return 1 }
            guard loadSources(host) != nil, request(host, "POST", "open") != nil else {
                fail("Couldn't open the menu. Quit Hush, then run: hush open")
                return 1
            }
            return 0
        }

        guard let current = loadSources(host) else {
            fail("Hush isn't running on \(host). Start it with: open -a Hush")
            return 1
        }

        var path: String
        var muting: String?  // the one app being muted, if any
        switch command {
        case "ls", "list": path = ""
        case "silence": path = "silence"
        case "unmute" where target == "all" || target.isEmpty: path = "unmute"
        case "mute", "unmute", "kill":
            guard let source = match(target, in: current) else {
                fail(target.isEmpty ? "Which app? Try: hush \(command) chrome" : "Nothing called “\(target)” is playing on \(host).")
                return 1
            }
            if command == "mute" { muting = source.id }
            path = "\(command)/\(source.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? source.id)"
        default:
            // `hush chrome` mutes Chrome.
            if let source = match(args.joined(separator: " "), in: current) {
                muting = source.id
                path = "mute/\(source.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? source.id)"
                break
            }
            fail("Nothing called “\(args.joined(separator: " "))” is playing on \(host).\n\n\(usage)")
            return 1
        }

        var sources = current
        if !path.isEmpty {
            guard let updated = request(host, "POST", path) else {
                fail("Hush on \(host) didn't respond, so nothing may have changed.")
                return 1
            }
            sources = updated
        }
        // A mute counts once its tap is running, so wait for each one this command started.
        let started = Set(sources.filter { $0.muteState == .pending && (path == "silence" || $0.id == muting) }.map(\.id))
        let deadline = Date(timeIntervalSinceNow: 30)
        while sources.contains(where: { started.contains($0.id) && $0.muteState == .pending }), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
            guard let updated = request(host, "GET", "sources") else {
                fail("Lost contact with Hush on \(host) while muting.")
                return 1
            }
            sources = updated
        }
        let unfinished = sources.filter { started.contains($0.id) && !$0.isMuted }
        if json {
            let data = (try? JSONEncoder().encode(sources)) ?? Data()
            print(String(decoding: data, as: UTF8.self))
        } else {
            printTable(sources)
        }
        for source in unfinished {
            fail(source.muteError ?? (source.muteState == .pending
                ? "\(source.name) isn't muted yet. Look for a macOS permission prompt."
                : "\(source.name) was unmuted before the mute took hold."))
        }
        return unfinished.isEmpty ? 0 : 1
    }

    /// What's playing, starting Hush first if it isn't running on this Mac.
    private static func loadSources(_ host: String) -> [Source]? {
        if let sources = request(host, "GET", "sources") { return sources }
        guard host == "localhost" else { return nil }
        launchApp()
        for _ in 0..<10 {
            Thread.sleep(forTimeInterval: 0.25)
            if let sources = request(host, "GET", "sources") { return sources }
        }
        return nil
    }

    private static func match(_ query: String, in sources: [Source]) -> Source? {
        let q = query.lowercased()
        guard !q.isEmpty else { return nil }
        return sources.first { $0.id.lowercased() == q || $0.name.lowercased() == q }
            ?? sources.first { $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q) }
            ?? sources.first { $0.helpers.contains { $0.name.lowercased().contains(q) } }
    }

    private static func printTable(_ sources: [Source]) {
        guard !sources.isEmpty else { print("Nothing playing."); return }
        let width = sources.map(\.name.count).max() ?? 0
        for source in sources {
            let state = switch source.muteState {
            case .pending: "muting "
            case .failed: "failed "
            case nil: source.isMuted ? "muted  " : (source.isPlaying ? "playing" : "quiet  ")
            }
            let dot = source.isMuted ? "○" : "●"
            var helpers: [String] = []
            for helper in source.helpers where !helpers.contains(helper.name) { helpers.append(helper.name) }
            let name = source.name.padding(toLength: width, withPad: " ", startingAt: 0)
            print("\(dot) \(name)  \(state)  \(helpers.joined(separator: ", "))")
        }
    }

    private static func launchApp() {
        let app = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundleURL.path : "Hush"
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = app.hasSuffix(".app") ? ["-g", app] : ["-g", "-a", app]
        try? task.run()
        task.waitUntilExit()
    }

    private static func fail(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    private static func request(_ host: String, _ method: String, _ path: String) -> [Source]? {
        var req = URLRequest(url: URL(string: "http://\(host):\(RemoteServer.port)/\(path)")!, timeoutInterval: 4)
        req.httpMethod = method
        var result: [Source]?
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, _, _ in
            result = data.flatMap { try? JSONDecoder().decode([Source].self, from: $0) }
            done.signal()
        }.resume()
        done.wait()
        return result
    }
}
