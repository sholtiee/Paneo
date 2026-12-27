import AppKit
import CoreAudio
import IOKit.ps

struct WallpaperEnvironment {
    var sleeping = false
    var onBattery = false
    var lowPower = false
    var covered = Set<String>()
    var otherAudio = false

    func pauseReason(_ policy: WallpaperPolicy, displays: [WallpaperDisplay]) -> String? {
        if sleeping { return paneText("Screen locked or asleep", "Экран заблокирован или выключен") }
        if policy.pauseBattery && onBattery { return paneText("On battery", "Питание от аккумулятора") }
        if policy.pauseLowPower && lowPower { return paneText("Low Power Mode", "Энергосбережение") }
        if policy.pauseFullscreen && !displays.isEmpty && displays.allSatisfy({ covered.contains($0.id) }) {
            return paneText("Full-screen app", "Полноэкранное приложение")
        }
        return nil
    }

    @MainActor mutating func update(policy: WallpaperPolicy, displays: [WallpaperDisplay], checkAudio: Bool) {
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        if policy.pauseBattery, let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
            onBattery = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue
        }
        if sleeping { return }
        otherAudio = checkAudio && Self.hasOtherAudio()
        covered.removeAll()
        if policy.pauseFullscreen {
            let windows = WindowUtil.getWindowList(forceRefresh: true).filter { $0.level == 0 && $0.alpha > 0.95 && $0.pid != getpid() }
            let top = displays.first?.frame.maxY ?? 0
            for display in displays {
                let frame = display.frame.screenFlipped(primaryScreenMaxY: top).insetBy(dx: 1, dy: 1)
                if windows.contains(where: { $0.frame.contains(frame) }) { covered.insert(display.id) }
            }
        }
    }

    /// The public process list (macOS 14.2+) avoids listening to or recording audio.
    private static func hasOtherAudio() -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        func values(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [UInt32] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr,
                  size > 0, size % 4 == 0 else { return [] }
            var buffer = [UInt32](repeating: 0, count: Int(size) / 4)
            let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &buffer)
            return status == noErr ? buffer : []
        }
        let processes = values(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        return processes.contains {
            values($0, kAudioProcessPropertyIsRunningOutput).first == 1
                && values($0, kAudioProcessPropertyPID).first != UInt32(getpid())
        }
    }
}
