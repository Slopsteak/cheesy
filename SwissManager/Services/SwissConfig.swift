import Foundation

/// An order-preserving key=value document matching Swiss's .ini files.
/// Unknown keys and comments survive a round trip.
struct SwissINI: Equatable {
    enum Line: Equatable {
        case raw(String)
        case pair(key: String, value: String)
    }
    var lines: [Line] = []

    init(lines: [Line] = []) { self.lines = lines }

    init(text: String) {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for line in normalized.components(separatedBy: "\n") {
            if line.hasPrefix("#") || !line.contains("=") {
                lines.append(.raw(line))
            } else if let eq = line.firstIndex(of: "=") {
                lines.append(.pair(key: String(line[..<eq]), value: String(line[line.index(after: eq)...])))
            }
        }
        while case .raw(let s) = lines.last, s.isEmpty { lines.removeLast() }
    }

    init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url)
        self.init(text: String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self))
    }

    subscript(key: String) -> String? {
        get {
            for case let .pair(k, v) in lines where k == key { return v }
            return nil
        }
        set {
            if let idx = lines.firstIndex(where: { if case .pair(let k, _) = $0 { return k == key }; return false }) {
                if let newValue { lines[idx] = .pair(key: key, value: newValue) } else { lines.remove(at: idx) }
            } else if let newValue {
                // Insert before Swiss's end marker if present, otherwise append.
                if let end = lines.firstIndex(of: .raw("#!!Swiss Settings End!!")) {
                    lines.insert(.pair(key: key, value: newValue), at: end)
                } else {
                    lines.append(.pair(key: key, value: newValue))
                }
            }
        }
    }

    var keys: [String] { lines.compactMap { if case .pair(let k, _) = $0 { return k }; return nil } }

    /// Swiss writes CRLF line endings.
    var text: String {
        lines.map {
            switch $0 {
            case .raw(let s): return s
            case .pair(let k, let v): return "\(k)=\(v)"
            }
        }.joined(separator: "\r\n") + "\r\n"
    }

    func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
        ContiguousCopier.removeAppleDouble(for: url)
    }

    static func newGlobal() -> SwissINI {
        SwissINI(lines: [.raw("# Swiss Configuration File!"), .raw("# Anything written in here will be lost!"), .raw(""),
                         .raw("#!!Swiss Settings Start!!"), .raw("#!!Swiss Settings End!!"), .raw("")])
    }

    static func newGame(id: String, name: String) -> SwissINI {
        SwissINI(lines: [.raw("# Game specific configuration file. Created by Swiss"),
                         .pair(key: "ID", value: String(id.prefix(4))),
                         .pair(key: "Name", value: String(name.prefix(64))),
                         .pair(key: "Comment", value: ""),
                         .pair(key: "Status", value: "")])
    }
}

/// Description of one Swiss setting, mirroring the strings in Swiss's settings.c.
struct SwissOption: Identifiable, Hashable {
    enum Kind: Hashable {
        case choice([String])
        case bool          // "Yes"/"No"
        case text
        case number(ClosedRange<Int>, signed: Bool)
    }
    var key: String
    var label: String
    var kind: Kind
    var defaultValue: String
    var help: String = ""
    var id: String { key }
}

struct SwissOptionGroup: Identifiable {
    var title: String
    var symbol: String
    var options: [SwissOption]
    var id: String { title }
}

enum SwissOptions {
    static let gameVModes = ["Auto", "480i", "480sf", "240p", "960i", "480p", "1080i60", "540p60", "576i", "576sf", "288p", "1152i", "576p", "1080i50", "540p50"]
    static let hScale = ["Auto", "1:1", "11:10", "9:8", "640px", "656px", "672px", "704px", "720px"]
    static let vFilter = ["Auto", "0", "1", "2"]
    static let fieldRendering = ["Auto", "On", "Off", "TAA"]
    static let pixelCenter = ["No", "1/24", "1/12"]
    static let widescreen = ["No", "3D", "2D+3D"]
    static let pollRate = ["No", "VSync", "1000Hz", "500Hz", "350Hz", "300Hz", "250Hz", "200Hz", "150Hz", "120Hz", "100Hz"]
    static let stickAxes = ["No", "X", "Y", "X&Y"]
    static let triState = ["Off", "Auto", "On"]
    static let readSpeed = ["No", "Yes", "Wii"]
    static let memCardSlot = ["No", "Slot A", "Slot B"]
    static let languages = ["English", "German", "French", "Spanish", "Italian", "Dutch", "Japanese", "English (US)", "Default"]

    /// Options Swiss allows per game (written only when different from the global value).
    static let gameGroups: [SwissOptionGroup] = [
        SwissOptionGroup(title: "Video", symbol: "tv", options: [
            .init(key: "Force Video Mode", label: "Force Video Mode", kind: .choice(gameVModes), defaultValue: "Auto"),
            .init(key: "Force Horizontal Scale", label: "Horizontal Scale", kind: .choice(hScale), defaultValue: "Auto"),
            .init(key: "Force Vertical Offset", label: "Vertical Offset", kind: .number(-20...20, signed: true), defaultValue: "+0"),
            .init(key: "Force Vertical Filter", label: "Vertical Filter", kind: .choice(vFilter), defaultValue: "Auto"),
            .init(key: "Force Field Rendering", label: "Field Rendering", kind: .choice(fieldRendering), defaultValue: "Auto"),
            .init(key: "Fix Pixel Center", label: "Fix Pixel Center", kind: .choice(pixelCenter), defaultValue: "No"),
            .init(key: "Disable Alpha Dithering", label: "Disable Alpha Dithering", kind: .bool, defaultValue: "No"),
            .init(key: "Force Anisotropic Filter", label: "Force Anisotropic Filter", kind: .bool, defaultValue: "No"),
            .init(key: "Force Widescreen", label: "Force Widescreen", kind: .choice(widescreen), defaultValue: "No"),
            .init(key: "RetroTINK-4K Profile", label: "RetroTINK-4K Profile", kind: .number(0...12, signed: false), defaultValue: "0"),
        ]),
        SwissOptionGroup(title: "Input", symbol: "gamecontroller", options: [
            .init(key: "Force Polling Rate", label: "Force Polling Rate", kind: .choice(pollRate), defaultValue: "No"),
            .init(key: "Invert Camera Stick", label: "Invert Camera Stick", kind: .choice(stickAxes), defaultValue: "No"),
            .init(key: "Swap Camera Stick", label: "Swap Camera Stick", kind: .choice(stickAxes), defaultValue: "No"),
            .init(key: "Digital Trigger Level", label: "Digital Trigger Level", kind: .number(0...255, signed: false), defaultValue: "0"),
        ]),
        SwissOptionGroup(title: "Emulation", symbol: "cpu", options: [
            .init(key: "Game Language", label: "Game Language", kind: .choice(languages), defaultValue: "Default"),
            .init(key: "Emulate Audio Streaming", label: "Emulate Audio Streaming", kind: .choice(triState), defaultValue: "Auto"),
            .init(key: "Emulate Read Speed", label: "Emulate Read Speed", kind: .choice(readSpeed), defaultValue: "No"),
            .init(key: "Emulate Broadband Adapter", label: "Emulate Broadband Adapter", kind: .bool, defaultValue: "No"),
            .init(key: "Disable Memory Card", label: "Disable Memory Card", kind: .choice(memCardSlot), defaultValue: "No"),
            .init(key: "Disable Hypervisor", label: "Disable Hypervisor", kind: .bool, defaultValue: "No"),
            .init(key: "Prefer Clean Boot", label: "Prefer Clean Boot", kind: .bool, defaultValue: "No"),
        ]),
    ]

    /// Global settings (global.ini), grouped the way Swiss's settings screens are.
    static let globalGroups: [SwissOptionGroup] = [
        SwissOptionGroup(title: "System", symbol: "gearshape", options: [
            .init(key: "SD/IDE Speed", label: "SD/IDE Speed", kind: .choice(["16MHz", "32MHz"]), defaultValue: "32MHz"),
            .init(key: "System Boot Mode", label: "System Boot Mode", kind: .choice(["Default", "Production"]), defaultValue: "Default"),
            .init(key: "System Sound", label: "System Sound", kind: .choice(["Mono", "Stereo"]), defaultValue: "Stereo"),
            .init(key: "System Video", label: "System Video", kind: .choice(["NTSC", "PAL", "PAL-M"]), defaultValue: "NTSC"),
            .init(key: "Screen Position", label: "Screen Position", kind: .number(-32...32, signed: true), defaultValue: "+0"),
            .init(key: "System Language", label: "System Language", kind: .choice(languages), defaultValue: "English (US)"),
            .init(key: "System Time Zone", label: "Time Zone", kind: .text, defaultValue: ""),
            .init(key: "Swiss Video Mode", label: "Swiss Video Mode", kind: .choice(["Auto", "480i", "480sf", "240p", "480p", "576i", "576sf", "288p", "576p"]), defaultValue: "Auto"),
            .init(key: "Configure Audio Buffer", label: "Configure Audio Buffer", kind: .choice(triState), defaultValue: "Auto"),
            .init(key: "Disable PAD Recalibration", label: "Disable PAD Recalibration", kind: .bool, defaultValue: "No"),
            .init(key: "Disable PAD Rumble", label: "Disable PAD Rumble", kind: .bool, defaultValue: "No"),
            .init(key: "Init DVD Drive at startup", label: "Init DVD Drive at Startup", kind: .bool, defaultValue: "No"),
            .init(key: "Stop DVD Drive motor", label: "Stop DVD Drive Motor", kind: .bool, defaultValue: "No"),
            .init(key: "AVECompat", label: "AVE Compatibility", kind: .choice(["AVE N-DOL", "AVE P-DOL", "CMPV-DOL", "GCDigital", "GCVideo", "AVE-RVL"]), defaultValue: "AVE N-DOL"),
            .init(key: "Force DTV Status", label: "Force DTV Status", kind: .choice(["No", "Yes", "Region Switch"]), defaultValue: "No"),
            .init(key: "Force Video Active", label: "Force Video Active", kind: .bool, defaultValue: "No"),
            .init(key: "Pause for resolution change", label: "Pause for Resolution Change", kind: .bool, defaultValue: "No"),
        ]),
        SwissOptionGroup(title: "Browser & Boot", symbol: "folder", options: [
            .init(key: "FileBrowserType", label: "File Browser", kind: .choice(["Standard", "Fullwidth", "Carousel"]), defaultValue: "Standard"),
            .init(key: "GameBrowserType", label: "Game Browser", kind: .choice(["Standard", "Fullwidth", "Carousel"]), defaultValue: "Standard"),
            .init(key: "AppsBrowserType", label: "Apps Browser", kind: .choice(["Standard", "Fullwidth", "Carousel"]), defaultValue: "Standard"),
            .init(key: "Hide Unknown file types", label: "Hide Unknown File Types", kind: .bool, defaultValue: "No"),
            .init(key: "ShowHiddenFiles", label: "Show Hidden Files", kind: .bool, defaultValue: "No"),
            .init(key: "Enable File Management", label: "Enable File Management", kind: .bool, defaultValue: "No"),
            .init(key: "RecentListLevel", label: "Recent List", kind: .choice(["Off", "Lazy", "On"]), defaultValue: "On"),
            .init(key: "FlattenDir", label: "Flatten Directory", kind: .text, defaultValue: ""),
            .init(key: "Autoload", label: "Autoload", kind: .text, defaultValue: ""),
            .init(key: "AutoBoot", label: "Auto Boot", kind: .bool, defaultValue: "No"),
            .init(key: "AutoCheats", label: "Auto Cheats", kind: .bool, defaultValue: "No"),
            .init(key: "IGRType", label: "In-Game Reset", kind: .choice(["Disabled", "Reboot", "Apploader"]), defaultValue: "Disabled"),
            .init(key: "BS2Boot", label: "Boot Through IPL", kind: .choice(["No", "Yes", "Sound 1", "Sound 2"]), defaultValue: "No"),
        ]),
        SwissOptionGroup(title: "Default Game Settings", symbol: "gamecontroller", options:
            gameGroups.flatMap(\.options).filter { $0.key != "Game Language" && $0.key != "Force Video Mode" } + [
            .init(key: "Force NTSC Video Mode", label: "Force NTSC Video Mode", kind: .choice(gameVModes), defaultValue: "Auto"),
            .init(key: "Force PAL Video Mode", label: "Force PAL Video Mode", kind: .choice(gameVModes), defaultValue: "Auto"),
            .init(key: "Emulate Memory Card", label: "Emulate Memory Card", kind: .bool, defaultValue: "No"),
            .init(key: "Disable Video Patches", label: "Disable Video Patches", kind: .choice(["None", "Game", "All"]), defaultValue: "None"),
        ]),
        SwissOptionGroup(title: "Network", symbol: "network", options: [
            .init(key: "InitNetwork", label: "Init Network at Startup", kind: .bool, defaultValue: "No"),
            .init(key: "BBAUseDHCP", label: "Use DHCP", kind: .bool, defaultValue: "Yes"),
            .init(key: "BBALocalIP", label: "Local IP", kind: .text, defaultValue: ""),
            .init(key: "BBANetmask", label: "Netmask Bits", kind: .number(0...32, signed: false), defaultValue: "24"),
            .init(key: "BBAGateway", label: "Gateway", kind: .text, defaultValue: ""),
            .init(key: "SNTPHostIP", label: "SNTP Server", kind: .text, defaultValue: ""),
            .init(key: "SMBHostIP", label: "SMB Host", kind: .text, defaultValue: ""),
            .init(key: "SMBShareName", label: "SMB Share", kind: .text, defaultValue: ""),
            .init(key: "SMBUserName", label: "SMB User", kind: .text, defaultValue: ""),
            .init(key: "SMBPassword", label: "SMB Password", kind: .text, defaultValue: ""),
            .init(key: "FTPHostIP", label: "FTP Host", kind: .text, defaultValue: ""),
            .init(key: "FTPPort", label: "FTP Port", kind: .number(1...65535, signed: false), defaultValue: "21"),
            .init(key: "FTPUserName", label: "FTP User", kind: .text, defaultValue: ""),
            .init(key: "FTPPassword", label: "FTP Password", kind: .text, defaultValue: ""),
            .init(key: "FTPUsePasv", label: "FTP Passive Mode", kind: .bool, defaultValue: "No"),
            .init(key: "FSPHostIP", label: "FSP Host", kind: .text, defaultValue: ""),
            .init(key: "FSPPort", label: "FSP Port", kind: .number(1...65535, signed: false), defaultValue: "21"),
            .init(key: "FSPPassword", label: "FSP Password", kind: .text, defaultValue: ""),
            .init(key: "RT4KHostIP", label: "RetroTINK-4K Host", kind: .text, defaultValue: ""),
            .init(key: "RT4KPort", label: "RetroTINK-4K Port", kind: .number(0...65535, signed: false), defaultValue: "0"),
            .init(key: "RT4KOptim", label: "RetroTINK-4K Optimizations", kind: .bool, defaultValue: "No"),
        ]),
        SwissOptionGroup(title: "Debugging", symbol: "ladybug", options: [
            .init(key: "Enable USB Gecko", label: "Enable USB Gecko", kind: .choice(["No", "Slot A", "Slot B", "Serial Port 2"]), defaultValue: "No"),
            .init(key: "Wait for USB Gecko", label: "Wait for USB Gecko", kind: .bool, defaultValue: "No"),
            .init(key: "Enable WiiRD debug", label: "Enable WiiRD Debug", kind: .bool, defaultValue: "No"),
        ]),
    ]

    static var knownGlobalKeys: Set<String> { Set(globalGroups.flatMap(\.options).map(\.key)) }
    /// Keys Swiss maintains itself that the editor should leave alone.
    static let internalGlobalKeys: Set<String> = ["Last DTV Status", "GCLoaderHWVersion", "GCLoaderTopVersion"]
}
