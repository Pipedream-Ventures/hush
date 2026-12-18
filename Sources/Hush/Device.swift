import Foundation
import IOKit
import IOKit.ps

/// This Mac's name and shape, shown in section headers and sent to peers.
struct Device {
    enum Kind: String {
        case laptop, studio, mini, imac, pro, desktop

        var symbol: String {
            switch self {
            case .laptop: "laptopcomputer"
            case .studio: "macstudio"
            case .mini: "macmini"
            case .imac: "desktopcomputer"
            case .pro: "macpro.gen3"
            case .desktop: "desktopcomputer"
            }
        }
    }

    let name: String
    let kind: Kind

    static let local = Device(name: Host.current().localizedName ?? "This Mac", kind: detectKind())

    private static func detectKind() -> Kind {
        let product = productName().lowercased()
        if product.contains("macbook") || hasInternalBattery() { return .laptop }
        if product.contains("studio") { return .studio }
        if product.contains("mini") { return .mini }
        if product.contains("imac") { return .imac }
        if product.contains("mac pro") { return .pro }
        return .desktop
    }

    /// "Mac Studio (2025)" on Apple silicon.
    private static func productName() -> String {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        defer { IOObjectRelease(entry) }
        guard entry != 0,
              let data = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?
                  .takeRetainedValue() as? Data
        else { return "" }
        return String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func hasInternalBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        return list.contains { source in
            let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            return description?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }
}
