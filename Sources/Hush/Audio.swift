import AppKit
import CoreAudio
import Darwin

/// One app (or orphan process) that owns audio-producing processes.
struct Source: Identifiable, Codable, Equatable {
    var id: String            // grouping key: app bundle id, "sim:<bundle>", or "pid:<n>"
    var name: String
    var bundleID: String?
    var appPath: String?
    var isPlaying: Bool
    var isMuted: Bool         // the tap is running and the app is silent
    var helpers: [Helper]     // processes playing audio that are not the app itself
    var muteState: MuteState? // a mute that isn't in force; older Hush versions don't send it
    var muteError: String?    // why it failed
}

enum MuteState: String, Codable { case pending, failed }

struct Helper: Codable, Equatable, Hashable {
    var pid: Int32
    var name: String
}

// MARK: - Core Audio property helpers

private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
}

private func read<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ fallback: T) -> T {
    var addr = address(selector)
    var value = fallback
    var size = UInt32(MemoryLayout<T>.size)
    let status = AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value)
    return status == noErr ? value : fallback
}

private func readString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var addr = address(selector)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr, let value else { return nil }
    let string = value.takeRetainedValue() as String
    return string.isEmpty ? nil : string
}

private func processObjects() -> [AudioObjectID] {
    var addr = address(kAudioHardwarePropertyProcessObjectList)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
    return ids
}

// MARK: - Process ownership

private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
private let responsiblePID: ResponsibleFn? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
    .map { unsafeBitCast($0, to: ResponsibleFn.self) }

private func parentPID(_ pid: pid_t) -> pid_t? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    return pid_t(info.pbi_ppid)
}

func processPath(_ pid: pid_t) -> String? {
    var buffer = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
    return String(cString: buffer)
}

private func guiApp(_ pid: pid_t) -> NSRunningApplication? {
    guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { return nil }
    return app
}

/// The app a helper process belongs to: its responsible app first, then up the parent chain.
private func owningApp(_ pid: pid_t) -> NSRunningApplication? {
    if let responsible = responsiblePID?(pid), responsible > 0, let app = guiApp(responsible) { return app }
    var current: pid_t? = pid
    while let p = current, p > 1 {
        if let app = guiApp(p) { return app }
        current = parentPID(p)
    }
    return nil
}

/// The `.app` bundle a binary lives in, if any.
private func enclosingApp(_ path: String) -> String? {
    var url = URL(fileURLWithPath: path)
    while url.pathComponents.count > 1 {
        url.deleteLastPathComponent()
        if url.pathExtension == "app" { return url.path }
    }
    return nil
}

/// Processes launched inside an iOS Simulator descend from `launchd_sim`.
private func isSimulatorProcess(_ pid: pid_t) -> Bool {
    var current: pid_t? = pid
    while let p = current, p > 1 {
        if let path = processPath(p), path.hasSuffix("/launchd_sim") || path.contains("/CoreSimulator/") { return true }
        current = parentPID(p)
    }
    return false
}

/// Readable names for system helpers that play audio on an app's behalf.
func friendlyName(_ process: String) -> String {
    if process.hasPrefix("com.apple.WebKit") { return "Web content" }
    if process.hasPrefix("com.apple.") { return String(process.dropFirst("com.apple.".count)) }
    return process
}

// MARK: - Mute via Core Audio process tap

struct MuteFailure: Error {
    let step: String
    let status: OSStatus

    static func check(_ step: String, _ status: OSStatus) throws {
        if status != noErr { throw MuteFailure(step: step, status: status) }
    }
}

/// A private, muting tap over a set of process objects, kept alive by an aggregate device that reads it.
final class MuteTap {
    let processes: Set<AudioObjectID>
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?

    /// Returns only once the tap is running, which is when the audio goes silent.
    init(processes: Set<AudioObjectID>, name: String) throws {
        self.processes = processes
        let description = CATapDescription(stereoMixdownOfProcesses: Array(processes))
        description.name = "Hush: \(name)"
        description.isPrivate = true
        description.muteBehavior = .muted
        // If a step throws, deinit tears down the ones before it.
        try MuteFailure.check("create tap", AudioHardwareCreateProcessTap(description, &tapID))

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Hush \(name)",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        try MuteFailure.check("create device", AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &deviceID))
        // Reading the tap keeps the mute in force. The block discards the audio.
        try MuteFailure.check("create reader", AudioDeviceCreateIOProcIDWithBlock(&ioProc, deviceID, nil, { _, _, _, _, _ in }))
        try MuteFailure.check("start device", AudioDeviceStart(deviceID, ioProc))
    }

    func stop() {
        if let ioProc {
            AudioDeviceStop(deviceID, ioProc)
            AudioDeviceDestroyIOProcID(deviceID, ioProc)
        }
        ioProc = nil
        if deviceID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(deviceID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        deviceID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    deinit { stop() }
}

// MARK: - Monitor

@MainActor
final class AudioMonitor: ObservableObject {
    @Published private(set) var sources: [Source] = []

    /// Apps "Silence agents" leaves alone: real listening, not agent noise.
    static let keepPlaying: Set<String> = [
        "com.apple.Music", "com.spotify.client", "com.apple.podcasts", "com.apple.FaceTime",
        "us.zoom.xos", "com.apple.TV", "com.tinyspeck.slackmacgap", "com.apple.QuickTimePlayerX",
    ]

    private var mutedKeys: Set<String> = []       // what the user wants muted
    private var failures: [String: String] = [:]  // mutes that failed, until the user acts on them
    private var taps: [String: MuteTap] = [:]
    private var pending: Set<String> = []
    private let tapQueue = DispatchQueue(label: "hush.taps")
    private var objectsByKey: [String: Set<AudioObjectID>] = [:]
    private var timer: Timer?

    var muteError: String? { sources.lazy.compactMap(\.muteError).first }
    var isPlaying: Bool { sources.contains { $0.isPlaying && !$0.isMuted } }

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        var groups: [String: Source] = [:]
        var objects: [String: Set<AudioObjectID>] = [:]
        let ownPID = getpid()

        for object in processObjects() {
            let pid: pid_t = read(object, kAudioProcessPropertyPID, -1)
            guard pid > 0, pid != ownPID else { continue }
            let playing: UInt32 = read(object, kAudioProcessPropertyIsRunningOutput, 0)
            let path = processPath(pid)
            let processName = path.map { ($0 as NSString).lastPathComponent } ?? "pid \(pid)"
            let processBundle = readString(object, kAudioProcessPropertyBundleID)

            var key: String
            var source: Source
            if let path, path.contains("/CoreSimulator/Devices/"), let appPath = enclosingApp(path) {
                // An app running in the iOS Simulator: show it by name with its own icon.
                key = "sim:\(processBundle ?? processName)"
                let name = FileManager.default.displayName(atPath: appPath).replacingOccurrences(of: ".app", with: "")
                source = Source(id: key, name: name, bundleID: "com.apple.iphonesimulator",
                                appPath: appPath, isPlaying: false, isMuted: false, helpers: [])
            } else if isSimulatorProcess(pid) {
                // A Simulator system process, like the WebKit GPU process behind a web view.
                key = "sim:\(processBundle ?? processName)"
                source = Source(id: key, name: friendlyName(processName), bundleID: "com.apple.iphonesimulator",
                                appPath: nil, isPlaying: false, isMuted: false, helpers: [])
            } else if let app = owningApp(pid) {
                key = app.bundleIdentifier ?? "pid:\(app.processIdentifier)"
                source = Source(id: key, name: app.localizedName ?? processName, bundleID: app.bundleIdentifier,
                                appPath: app.bundleURL?.path, isPlaying: false, isMuted: false, helpers: [])
            } else {
                key = "pid:\(pid)"
                source = Source(id: key, name: friendlyName(processName), bundleID: processBundle, appPath: nil,
                                isPlaying: false, isMuted: false, helpers: [])
            }

            source = groups[key] ?? source
            objects[key, default: []].insert(object)
            if playing != 0 {
                source.isPlaying = true
                let isAppItself = guiApp(pid) != nil
                if !isAppItself || key.hasPrefix("sim:") || key.hasPrefix("pid:") {
                    source.helpers.append(Helper(pid: pid, name: processName))
                }
            }
            groups[key] = source
        }

        objectsByKey = objects
        failures = failures.filter { objects[$0.key] != nil }
        syncTaps(names: groups.mapValues(\.name))

        let next = groups.values
            .filter { $0.isPlaying || mutedKeys.contains($0.id) || failures[$0.id] != nil }
            .map {
                var s = $0
                let wanted = mutedKeys.contains(s.id)
                s.isMuted = wanted && taps[s.id] != nil
                s.muteError = failures[s.id]
                s.muteState = s.muteError != nil ? .failed : (wanted && !s.isMuted ? .pending : nil)
                return s
            }
            .sorted { ($0.isPlaying ? 0 : 1, $0.name) < ($1.isPlaying ? 0 : 1, $1.name) }
        if next != sources { sources = next }
    }

    /// Keep one tap per muted source, rebuilt when its set of audio processes changes.
    private func syncTaps(names: [String: String]) {
        for (key, tap) in taps where !mutedKeys.contains(key) || objectsByKey[key] != tap.processes {
            taps[key] = nil
            tapQueue.async { tap.stop() }
        }
        for key in mutedKeys where taps[key] == nil && !pending.contains(key) {
            guard let processes = objectsByKey[key], !processes.isEmpty else { continue }
            let name = names[key] ?? key
            pending.insert(key)
            // Starting the tap can block for a long time while macOS asks for permission.
            tapQueue.async {
                let result = Result { try MuteTap(processes: processes, name: name) }
                DispatchQueue.main.async { self.finish(key, name: name, processes: processes, result) }
            }
        }
    }

    private func finish(_ key: String, name: String, processes: Set<AudioObjectID>, _ result: Result<MuteTap, Error>) {
        refresh()  // still pending, so this only updates the process list
        pending.remove(key)
        switch result {
        case .success(let tap):
            if mutedKeys.contains(key) { taps[key] = tap } else { tapQueue.async { tap.stop() } }
        case .failure(let error):
            NSLog("Hush couldn't mute %@: %@", name, "\(error)")
            // If the app's audio processes changed meanwhile, the refresh below tries the new ones instead.
            if mutedKeys.contains(key), objectsByKey[key] == processes {
                let detail = (error as? MuteFailure).map { "\($0.step), error \($0.status)" } ?? "\(error)"
                mutedKeys.remove(key)
                failures[key] = "Couldn't mute \(name) (\(detail)). Try again, or check that Hush is allowed under "
                    + "Privacy & Security → Screen & System Audio Recording."
            }
        }
        refresh()
    }

    func setMuted(_ key: String, _ muted: Bool) {
        failures[key] = nil
        if muted { mutedKeys.insert(key) } else { mutedKeys.remove(key) }
        refresh()
    }

    func toggle(_ key: String) { setMuted(key, !mutedKeys.contains(key)) }

    func silenceAgents() {
        for source in sources where source.isPlaying && !Self.keepPlaying.contains(source.bundleID ?? "") {
            failures[source.id] = nil
            mutedKeys.insert(source.id)
        }
        refresh()
    }

    func unmuteAll() {
        failures.removeAll()
        mutedKeys.removeAll()
        refresh()
    }

    /// Kill the helper processes playing audio for a source. Never the app itself.
    func killHelpers(_ key: String) {
        guard let source = sources.first(where: { $0.id == key }) else { return }
        for helper in source.helpers { kill(helper.pid, SIGTERM) }
        refresh()
    }
}
