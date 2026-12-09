import CoreAudio
import CoreMediaIO
import Foundation

/// Whether any app is using the camera or microphone right now.
///
/// Event-driven: CoreAudio / CoreMediaIO call us when a device starts or stops, so there's no polling.
/// macOS only exposes *that* a device is in use, not which app is using it.
@MainActor
final class DeviceInUse: ObservableObject {
    @Published private(set) var cameraOn = false
    @Published private(set) var micOn = false

    private var micDevice = AudioObjectID(kAudioObjectUnknown)
    private var cameras: [CMIOObjectID] = []

    private var micRunningAddr = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    private var defaultInputAddr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultInputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    private lazy var micListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateMic() } }
    }
    private lazy var cameraListener: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateCamera() } }
    }

    init() {
        // Follow the default input device (e.g. switching to AirPods' mic).
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultInputAddr, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.bindMic() }
        }
        bindMic()

        var devicesAddr = Self.cmioAddress(kCMIOHardwarePropertyDevices)
        CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &devicesAddr, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.bindCameras() }
        }
        bindCameras()
    }

    // MARK: Microphone

    private func bindMic() {
        if micDevice != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(micDevice, &micRunningAddr, .main, micListener)
        }
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defaultInputAddr, 0, nil, &size, &id)
        micDevice = id
        if id != kAudioObjectUnknown {
            AudioObjectAddPropertyListenerBlock(id, &micRunningAddr, .main, micListener)
        }
        updateMic()
    }

    private func updateMic() {
        guard micDevice != kAudioObjectUnknown else { micOn = false; return }
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(micDevice, &micRunningAddr, 0, nil, &size, &running)
        if micOn != (running != 0) { micOn = running != 0 }
    }

    // MARK: Camera

    private static func cmioAddress(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(selector),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private func bindCameras() {
        var running = Self.cmioAddress(kCMIODevicePropertyDeviceIsRunningSomewhere)
        for id in cameras {
            CMIOObjectRemovePropertyListenerBlock(id, &running, .main, cameraListener)
        }
        var addr = Self.cmioAddress(kCMIOHardwarePropertyDevices)
        var size: UInt32 = 0
        CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &size)
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, size, &used, &ids)
        cameras = ids
        for id in cameras {
            CMIOObjectAddPropertyListenerBlock(id, &running, .main, cameraListener)
        }
        updateCamera()
    }

    private func updateCamera() {
        var addr = Self.cmioAddress(kCMIODevicePropertyDeviceIsRunningSomewhere)
        var any = false
        for id in cameras {
            var running: UInt32 = 0
            var used: UInt32 = 0
            CMIOObjectGetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &running)
            if running != 0 { any = true; break }
        }
        if cameraOn != any { cameraOn = any }
    }
}
