import Foundation
import Darwin

/// Reads the CPU die temperature on Apple silicon through the private IOHIDEventSystem API
/// (the same route the open-source Stats app uses). Symbols are loaded with dlsym, so if a macOS update
/// removes or changes them we just get `nil` and the UI falls back to the thermal state.
final class TemperatureSampler {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> OpaquePointer?
    private typealias SetMatchingFn = @convention(c) (OpaquePointer, CFDictionary) -> Int32
    private typealias CopyServicesFn = @convention(c) (OpaquePointer) -> Unmanaged<CFArray>?
    private typealias CopyPropertyFn = @convention(c) (OpaquePointer, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventFn = @convention(c) (OpaquePointer, Int64, Int32, Int64) -> OpaquePointer?
    private typealias GetFloatFn = @convention(c) (OpaquePointer, Int32) -> Double

    private static let kTemperatureEvent: Int64 = 15

    private var copyEvent: CopyEventFn?
    private var getFloat: GetFloatFn?
    /// (sensor name, service) pairs, resolved once.
    private(set) var sensors: [(String, OpaquePointer)] = []
    private var services: CFArray?
    private var available = false

    init() {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else { return }
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(h, name).map { unsafeBitCast($0, to: type) }
        }
        guard let create = sym("IOHIDEventSystemClientCreate", CreateFn.self),
              let setMatching = sym("IOHIDEventSystemClientSetMatching", SetMatchingFn.self),
              let copyServices = sym("IOHIDEventSystemClientCopyServices", CopyServicesFn.self),
              let copyProperty = sym("IOHIDServiceClientCopyProperty", CopyPropertyFn.self),
              let copyEvent = sym("IOHIDServiceClientCopyEvent", CopyEventFn.self),
              let getFloat = sym("IOHIDEventGetFloatValue", GetFloatFn.self),
              let client = create(kCFAllocatorDefault)
        else { return }

        // Vendor usage page 0xff00, usage 5 = temperature sensors.
        let matching = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary
        _ = setMatching(client, matching)
        guard let list = copyServices(client)?.takeRetainedValue() else { return }

        var all: [(String, OpaquePointer)] = []
        for i in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
            let service = OpaquePointer(raw)
            let name = copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String ?? ""
            all.append((name, service))
        }

        // Prefer the CPU die sensors; fall back to any PMU sensor.
        let die = all.filter { $0.0.lowercased().contains("tdie") }
        let pmu = all.filter { $0.0.hasPrefix("PMU") }
        sensors = !die.isEmpty ? die : pmu
        services = list            // keeps the service objects alive
        self.copyEvent = copyEvent
        self.getFloat = getFloat
        available = !sensors.isEmpty
        // The client is intentionally kept for the life of the app.
    }

    /// Every sensor we read, by name, in °C. Useful for checking against other tools.
    func readings() -> [(name: String, celsius: Double)] {
        guard available, let copyEvent, let getFloat else { return [] }
        let field = Int32(Self.kTemperatureEvent << 16)
        var out: [(String, Double)] = []
        for (name, service) in sensors {
            guard let event = copyEvent(service, Self.kTemperatureEvent, 0, 0) else { continue }
            let v = getFloat(event, field)
            Unmanaged<AnyObject>.fromOpaque(UnsafeRawPointer(event)).release()
            if v > 5, v < 130 { out.append((name, v)) }
        }
        return out
    }

    /// The hottest CPU die sensor in °C (what Stats and iStat show as "CPU"), or nil if it can't be read.
    /// The average understates it: most die sensors sit near idle cores and read well below the busy ones.
    func sample() -> Double? {
        readings().map(\.celsius).max()
    }
}
