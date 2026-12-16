import Foundation
import IOKit.hid

/// Mouse state, parsed from the reply to command 0x06 of the Keychron Launcher "8k" protocol.
struct MouseStatus {
    /// Polling rate in Hz for each rate code used by the firmware.
    static let pollingHz = [125, 500, 1000, 2000, 4000, 8000, 250]

    var battery: Int
    var charging: Bool
    var profile: Int
    /// DPI value of each stage.
    var dpiLevels: [Int]
    /// Rate code of each polling stage (index into `pollingHz`), always 6 raw bytes.
    var pollingCodes: [UInt8]
    var pollingCount: Int
    /// Current stage per work mode: 0 = cable, 1 = 2.4 GHz, 2 = Bluetooth.
    var dpiLevelByMode: [Int]
    var pollingLevelByMode: [Int]

    var pollingLevels: [Int] {
        pollingCodes.prefix(pollingCount).map { Self.pollingHz.indices.contains(Int($0)) ? Self.pollingHz[Int($0)] : 0 }
    }

    func dpiLevel(_ link: Link?) -> Int { dpiLevelByMode[link == .receiver ? 1 : 0] }
    func pollingLevel(_ link: Link?) -> Int { pollingLevelByMode[link == .receiver ? 1 : 0] }

    /// `p` is the payload of report 0xB4, without the report ID byte.
    init?(payload p: [UInt8]) {
        guard p.count >= 51, p[0] == 0x06 else { return nil }
        let level = Int(p[19] & 0x7f)
        guard level <= 100 else { return nil }
        battery = level
        charging = p[19] >> 7 == 1
        profile = Int(p[1])
        let count = min(Int(p[16]), 5)
        dpiLevels = (0..<count).map { Int(p[5 + $0 * 2]) | Int(p[6 + $0 * 2]) << 8 }
        dpiLevelByMode = (2...4).map { Int(p[$0] & 0x0f) }
        pollingLevelByMode = (2...4).map { Int(p[$0] >> 4) }
        pollingCodes = Array(p[43..<49])
        pollingCount = min(p[49] == 0 ? 6 : Int(p[49]), 6)
    }
}

enum Link {
    case cable, receiver
}

/// Talks to the Keychron M6 (over cable) or the Link-KM receiver (2.4 GHz) through the
/// vendor HID interface (usage page 0xFFC1):
///   0xB3 out 63 bytes / 0xB4 in 63 bytes — long commands
///   0xB5 out 20 bytes / 0xB6 in 20 bytes — short commands and ACK/errors (0xE4)
final class M6HID {
    static let vendorID = 0x3434
    static let receiverPID = 0xD026

    private final class Entry {
        let device: IOHIDDevice
        let link: Link
        let buffer: UnsafeMutablePointer<UInt8>
        init(device: IOHIDDevice, link: Link) {
            self.device = device
            self.link = link
            buffer = .allocate(capacity: 256)
        }
        deinit { buffer.deallocate() }
    }

    /// Called on the main thread whenever the state changes.
    var onUpdate: (() -> Void)?

    private(set) var status: MouseStatus?
    private(set) var link: Link?
    private(set) var updatedAt: Date?
    /// false when the latest request got no valid reply.
    private(set) var responding = false
    /// Last ACK for a settings command; status 0 means accepted.
    private(set) var lastSetResult: (command: UInt8, status: UInt8)?
    var hasDevice: Bool { !entries.isEmpty }
    var hasReceiver: Bool { entries.contains { $0.link == .receiver } }

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var entries: [Entry] = []
    private let ioQueue = DispatchQueue(label: "m6battery.hid")
    private var refreshToken = 0

    func start() {
        // Match only the vendor configuration interface, never the keyboard/mouse input
        // interfaces, so the app does not read (or appear to read) what the user types or clicks.
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: Self.vendorID,
            kIOHIDDeviceUsagePageKey: 0xFFC1,
            kIOHIDDeviceUsageKey: 1,
        ] as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            Unmanaged<M6HID>.fromOpaque(ctx!).takeUnretainedValue().attached(device)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, device in
            Unmanaged<M6HID>.fromOpaque(ctx!).takeUnretainedValue().detached(device)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    func refresh() {
        refreshToken += 1
        let token = refreshToken
        let started = Date()
        for entry in entries {
            let device = entry.device
            ioQueue.async {
                var out = [UInt8](repeating: 0, count: 64)
                out[0] = 0xB3
                out[1] = 0x06
                _ = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0xB3, out, out.count)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, token == self.refreshToken else { return }
            if (self.updatedAt ?? .distantPast) < started {
                self.responding = false
                self.onUpdate?()
            }
        }
    }

    /// A few spaced refreshes, for when the mouse is switching between cable and 2.4 GHz
    /// and needs some seconds before it answers on the new link.
    func refreshBurst() {
        for delay in [1.0, 4.0, 10.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.refresh() }
        }
    }

    // MARK: - Settings

    /// Selects one of the stored DPI stages (command 0x40). The stage values are sent back unchanged.
    @discardableResult
    func setDPILevel(_ level: Int) -> Bool {
        guard let s = status, s.dpiLevels.indices.contains(level) else { return false }
        var cmd = [UInt8](repeating: 0, count: 20)
        cmd[0] = 0x40
        cmd[1] = UInt8(level); cmd[2] = UInt8(level); cmd[3] = UInt8(level)
        for (i, dpi) in s.dpiLevels.enumerated() {
            cmd[4 + i * 2] = UInt8(dpi & 0xff)
            cmd[5 + i * 2] = UInt8(dpi >> 8)
        }
        cmd[14] = UInt8(s.dpiLevels.count)
        return sendShort(cmd)
    }

    /// Selects one of the stored polling-rate stages (command 0x41).
    @discardableResult
    func setPollingLevel(_ level: Int) -> Bool {
        guard let s = status, (0..<s.pollingCount).contains(level) else { return false }
        var cmd = [UInt8](repeating: 0, count: 20)
        cmd[0] = 0x41
        cmd[1] = UInt8(level); cmd[2] = UInt8(level)
        for (i, code) in s.pollingCodes.enumerated() { cmd[3 + i] = code }
        cmd[9] = UInt8(s.pollingCount)
        return sendShort(cmd)
    }

    /// Sends a 20-byte command on report 0xB5 over the link the mouse last answered on.
    private func sendShort(_ cmd: [UInt8]) -> Bool {
        guard responding, let entry = entries.first(where: { $0.link == link }) else { return false }
        let device = entry.device
        ioQueue.async {
            let out = [0xB5] + cmd
            _ = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0xB5, out, out.count)
        }
        // Re-read the state so the UI shows what the mouse actually applied.
        for delay in [0.4, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.refresh() }
        }
        return true
    }

    // MARK: - Devices

    private func attached(_ device: IOHIDDevice) {
        guard !entries.contains(where: { $0.device == device }),
              let desc = IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString) as? Data,
              Self.hasVendorPage(desc) else { return }
        let pid = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
        let entry = Entry(device: device, link: pid == Self.receiverPID ? .receiver : .cable)
        guard IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return }
        IOHIDDeviceRegisterInputReportCallback(device, entry.buffer, 256, { ctx, _, sender, _, _, report, length in
            guard let ctx, let sender else { return }
            let me = Unmanaged<M6HID>.fromOpaque(ctx).takeUnretainedValue()
            let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
            me.received(Array(UnsafeBufferPointer(start: report, count: length)), from: device)
        }, Unmanaged.passUnretained(self).toOpaque())
        entries.append(entry)
        onUpdate?()
        refreshBurst()
    }

    private func detached(_ device: IOHIDDevice) {
        guard let i = entries.firstIndex(where: { $0.device == device }) else { return }
        let gone = entries.remove(at: i)
        if gone.link == link { responding = false }
        onUpdate?()
        refreshBurst()
    }

    private func received(_ report: [UInt8], from device: IOHIDDevice) {
        guard let entry = entries.first(where: { $0.device == device }), report.count > 4 else { return }
        let payload = Array(report.dropFirst())
        switch report[0] {
        case 0xB4:
            guard let parsed = MouseStatus(payload: payload) else { return }
            status = parsed
            link = entry.link
            updatedAt = Date()
            responding = true
            onUpdate?()
        case 0xB6 where payload[0] == 0xE4 && payload[2] == 0x06:
            // The receiver rejected the request: the mouse is not connected over 2.4 GHz.
            if link == entry.link || link == nil {
                responding = false
                onUpdate?()
            }
        case 0xB6 where payload[0] == 0xE4 && (payload[2] == 0x40 || payload[2] == 0x41):
            lastSetResult = (command: payload[2], status: payload[1])
            refresh()
        default:
            break
        }
    }

    /// Looks for "Usage Page (0xFFC1)" in the HID report descriptor.
    private static func hasVendorPage(_ desc: Data) -> Bool {
        let b = [UInt8](desc)
        guard b.count >= 3 else { return false }
        return (0...(b.count - 3)).contains { b[$0] == 0x06 && b[$0 + 1] == 0xC1 && b[$0 + 2] == 0xFF }
    }
}
