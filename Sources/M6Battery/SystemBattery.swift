import Foundation

/// Publishes the mouse as an accessory power source, the same way macOS lists the battery of
/// Bluetooth keyboards and AirPods, so it shows up in the system battery views.
///
/// This uses IOPSCreatePowerSource / IOPSSetPowerSourceDetails from IOKit, which are not
/// public API: they are looked up at run time and the feature turns itself off if they are missing.
final class SystemBattery {
    private typealias CreateFn = @convention(c) (UnsafeMutablePointer<OpaquePointer?>) -> Int32
    private typealias SetFn = @convention(c) (OpaquePointer?, CFDictionary) -> Int32
    private typealias ReleaseFn = @convention(c) (OpaquePointer?) -> Int32

    private let create: CreateFn?
    private let set: SetFn?
    private let release: ReleaseFn?
    private var source: OpaquePointer?
    private var published: (Int, Bool)?

    init() {
        let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
        create = dlsym(iokit, "IOPSCreatePowerSource").map { unsafeBitCast($0, to: CreateFn.self) }
        set = dlsym(iokit, "IOPSSetPowerSourceDetails").map { unsafeBitCast($0, to: SetFn.self) }
        release = dlsym(iokit, "IOPSReleasePowerSource").map { unsafeBitCast($0, to: ReleaseFn.self) }
    }

    func publish(percent: Int, charging: Bool) {
        guard let create, let set else { return }
        if let published, published == (percent, charging) { return }
        if source == nil, create(&source) != 0 { source = nil; return }
        let details: [String: Any] = [
            "Name": "Keychron M6",
            "Type": "Accessory Source",
            "Accessory Category": "Mouse",
            "Accessory Identifier": "local.m6battery.keychron-m6",
            "Transport Type": "USB",
            "Vendor ID": M6HID.vendorID,
            "Product ID": 0xD064,
            "Is Present": true,
            "Is Charging": charging,
            "Is Charged": charging && percent >= 100,
            "Power Source State": charging ? "AC Power" : "Battery Power",
            "Current Capacity": percent,
            "Max Capacity": 100,
            "Low Warn Level": 15,
        ]
        if set(source, details as CFDictionary) == 0 { published = (percent, charging) }
    }

    func withdraw() {
        guard let source else { return }
        _ = release?(source)
        self.source = nil
        published = nil
    }
}
