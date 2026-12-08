import Foundation
import CoreAudio
import AudioToolbox
import IOKit
import IOKit.graphics
import Darwin

public enum SystemController {

    // MARK: - Volume & Mute (CoreAudio)

    private static func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return status == noErr ? deviceID : nil
    }

    public static func getVolumeAndMute() -> (volume: Double, isMuted: Bool) {
        guard let deviceID = defaultOutputDeviceID() else { return (0, false) }

        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var volAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let volStatus = AudioObjectGetPropertyData(deviceID, &volAddress, 0, nil, &size, &volume)

        var mute: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let muteStatus = AudioObjectGetPropertyData(deviceID, &muteAddress, 0, nil, &muteSize, &mute)

        let pct = volStatus == noErr ? Double(volume) * 100.0 : 0.0
        let isMuted = muteStatus == noErr ? (mute != 0) : false
        return (pct, isMuted)
    }

    public static func setVolume(percent: Double) {
        guard let deviceID = defaultOutputDeviceID() else { return }
        var volume = Float32(min(max(percent / 100.0, 0.0), 1.0))
        let size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &volume)
    }

    public static func setMute(_ muted: Bool) {
        guard let deviceID = defaultOutputDeviceID() else { return }
        var muteVal: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &muteVal)
    }

    // MARK: - Brightness (IOKit)

    public static func getBrightness() -> Double? {
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iterator)
        guard result == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            var brightness: Float = 0
            if IODisplayGetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, &brightness) == kIOReturnSuccess {
                return Double(brightness) * 100.0
            }
        }
        return nil
    }

    public static func setBrightness(percent: Double) {
        let clamped = Float(min(max(percent / 100.0, 0.0), 1.0))
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iterator)
        guard result == kIOReturnSuccess else { return }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            IODisplaySetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, clamped)
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
    }

    // MARK: - Power & Lock

    public static func lockScreen() {
        // Use login.framework SACLockScreenImmediate if available; otherwise sleep display.
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/A/login", RTLD_LAZY),
           let sym = dlsym(handle, "SACLockScreenImmediate") {
            typealias LockFn = @convention(c) () -> Void
            let lockFn = unsafeBitCast(sym, to: LockFn.self)
            lockFn()
            dlclose(handle)
            return
        }
        runCommand("/usr/bin/pmset", args: ["displaysleepnow"])
    }

    public static func sleepMac() {
        runCommand("/usr/bin/pmset", args: ["sleepnow"])
    }

    private static func runCommand(_ path: String, args: [String]) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
    }
}
