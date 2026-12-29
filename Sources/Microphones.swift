import AVFoundation
import SwiftUI

/// Which microphone listens. Without a choice, or while the chosen one is gone, it is the one macOS uses.
enum Microphones {
    struct Device: Hashable { let id, name: String }

    /// The chosen one among those that are there. Another USB port can give it another id, so its name counts too, unless two have it.
    static func pick(_ id: String, _ name: String, among all: [Device]) -> Device? {
        guard !id.isEmpty else { return nil }
        let alike = all.filter { $0.name == name }
        return all.first { $0.id == id } ?? (alike.count == 1 ? alike[0] : nil)
    }

    static func all() -> [Device] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices.map { Device(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// Nil for the one macOS uses.
    static func current() -> AudioDeviceID? {
        let id = Settings.microphone
        guard !id.isEmpty else { return nil }
        return device(id) ?? pick(id, Settings.microphoneName, among: all()).flatMap { device($0.id) }
    }
    private static func device(_ id: String) -> AudioDeviceID? {
        var place = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var name = id as CFString, found = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafePointer(to: &name) { AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &place, UInt32(MemoryLayout<CFString>.size), $0, &size, &found) }
        return status == noErr && found != kAudioObjectUnknown ? found : nil
    }

    static func choose(_ device: Device?) {
        Settings.store.set(device?.name ?? "", forKey: "microphoneName")
        Settings.store.set(device?.id ?? "", forKey: "microphone")
        watch()
        onChange()
    }

    static var onChange: () -> Void = {}
    private static var isWatching = false
    /// macOS says when a device comes or goes. Without a choice nobody needs to know.
    static func watch() {
        guard !isWatching, !Settings.microphone.isEmpty else { return }
        isWatching = true
        var place = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &place, .main) { _, _ in onChange() }
    }
}

struct MicrophonePicker: View {
    @AppStorage("microphone") private var id = ""
    @AppStorage("microphoneName") private var name = ""
    @State private var all: [Microphones.Device] = []

    var body: some View {
        let here = Microphones.pick(id, name, among: all)
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Microphone").accessibilityHidden(true)
                Spacer(minLength: 8)
                Picker("Microphone", selection: Binding { here?.id ?? id } set: { new in Microphones.choose(all.first { $0.id == new }) }) {
                    Text("The one macOS uses").tag("")
                    ForEach(all, id: \.id) { Text($0.name).tag($0.id) }
                    if !id.isEmpty, here == nil { Text(name).tag(id) }
                }
                .pickerStyle(.menu).labelsHidden().frame(maxWidth: 190, alignment: .trailing)
            }
            if !id.isEmpty, here == nil {
                Text("“\(name)” isn't connected. Until it is back, I use the microphone that macOS uses.").font(.system(size: 11)).foregroundStyle(warning).fixedSize(horizontal: false, vertical: true)
            }
            MicrophoneTestRow(test: .shared)
        }
        .onAppear(perform: look)
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in look() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in look() }
    }
    private func look() { all = Microphones.all() }
}

/// With a made-up list. No device is asked for or opened.
func microphoneCheck() {
    typealias Device = Microphones.Device
    let mac = Device(id: "built-in", name: "MacBook Microphone"), usb = Device(id: "usb-1", name: "Desk Mic"), twin = Device(id: "usb-2", name: "Desk Mic")
    let pick = Microphones.pick
    precondition(pick("", "", [mac, usb]) == nil && pick("usb-1", "Desk Mic", [mac, usb, twin]) == usb && pick("usb-1", "Desk Mic", [mac]) == nil)
    precondition(pick("usb-9", "Desk Mic", [mac, usb]) == usb && pick("usb-9", "Desk Mic", [usb, twin]) == nil, "another port, and two alike")
}
