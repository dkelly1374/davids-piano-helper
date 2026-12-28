import SwiftUI
import CoreMIDI

// David's Piano Sheet Music Helper - native iPad milestone 1.
// Add this as ContentView.swift in a Swift Playground App project.
// Keep the App entry file created by Swift Playground.

final class PianoMIDI: ObservableObject {
    @Published var devices: [String] = []
    @Published var status = "MIDI not checked"
    @Published var activeNotes: Set<Int> = []
    @Published var lastNote = "None"

    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var connectedSources: [MIDIEndpointRef] = []

    init() {
        startMIDI()
    }

    private func startMIDI() {
        let result = MIDIClientCreateWithBlock("David's Piano Helper" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshDevices() }
        }
        guard result == noErr else {
            status = "MIDI client error: \(result)"
            return
        }
        let portResult = MIDIInputPortCreateWithBlock(client, "Piano Input" as CFString, &inputPort) { [weak self] packetList, _ in
            // Read incoming MIDI 1.0 packets while Core MIDI owns their memory.
            var messages: [(Int, Int, Bool)] = []
            let count = Int(packetList.pointee.numPackets)
            withUnsafePointer(to: packetList.pointee.packet) { firstPacket in
            var packet = firstPacket
            for _ in 0..<count {
                let bytes = withUnsafeBytes(of: packet.pointee.data) {
                    Array($0.prefix(Int(packet.pointee.length)))
                }
                var index = 0
                var runningStatus: UInt8 = 0
                while index < bytes.count {
                    let byte = bytes[index]
                    if byte >= 0x80 {
                        runningStatus = byte
                        index += 1
                    }
                    let kind = runningStatus & 0xF0
                    if kind == 0x90 || kind == 0x80 {
                        guard index + 1 < bytes.count else { break }
                        let pitch = Int(bytes[index])
                        let velocity = Int(bytes[index + 1])
                        messages.append((pitch, velocity, kind == 0x90 && velocity > 0))
                        index += 2
                    } else if kind == 0xB0 || kind == 0xA0 || kind == 0xE0 {
                        index += 2
                    } else if kind == 0xC0 || kind == 0xD0 {
                        index += 1
                    } else {
                        break
                    }
                }
                packet = MIDIPacketNext(packet)
            }
            }
            DispatchQueue.main.async {
                for (pitch, _, isOn) in messages {
                    self?.setNote(pitch, on: isOn)
                }
            }
        }
        guard portResult == noErr else {
            status = "MIDI input error: \(portResult)"
            return
        }
        refreshDevices()
    }

    func refreshDevices() {
        for source in connectedSources { MIDIPortDisconnectSource(inputPort, source) }
        connectedSources.removeAll()
        var names: [String] = []
        for index in 0..<MIDIGetNumberOfSources() {
            let source = MIDIGetSource(index)
            var name: Unmanaged<CFString>?
            let result = MIDIObjectGetStringProperty(source, kMIDIPropertyDisplayName, &name)
            let displayName = result == noErr
                ? (name?.takeRetainedValue() as String? ?? "MIDI Source \(index + 1)")
                : "MIDI Source \(index + 1)"
            if MIDIPortConnectSource(inputPort, source, nil) == noErr {
                connectedSources.append(source)
                names.append(displayName)
            }
        }
        devices = names
        status = names.isEmpty ? "No MIDI input connected" : "Connected: \(names.joined(separator: ", "))"
    }

    func setNote(_ midi: Int, on: Bool) {
        if on { activeNotes.insert(midi) } else { activeNotes.remove(midi) }
        if on { lastNote = Self.noteName(midi) }
    }

    static func noteName(_ midi: Int) -> String {
        let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return "\(names[midi % 12])\(midi / 12 - 1)"
    }

    deinit {
        if inputPort != 0 { MIDIPortDispose(inputPort) }
        if client != 0 { MIDIClientDispose(client) }
    }
}

struct PianoKeyboard: View {
    @ObservedObject var midi: PianoMIDI
    private let first = 21
    private let last = 108
    private let blackSemitones: Set<Int> = [1, 3, 6, 8, 10]

    var body: some View {
        GeometryReader { geometry in
            let whiteWidth = geometry.size.width / 52
            ZStack(alignment: .topLeading) {
                ForEach(first...last, id: \.self) { note in
                    if !blackSemitones.contains(note % 12) {
                        let index = whiteIndex(note)
                        Rectangle()
                            .fill(midi.activeNotes.contains(note) ? Color.pink : Color.white)
                            .overlay(Rectangle().stroke(.black.opacity(0.65), lineWidth: 0.6))
                            .overlay(alignment: .bottom) {
                                if note % 12 == 0 || note == 21 || note == 108 {
                                    Text(PianoMIDI.noteName(note))
                                        .font(.system(size: 8))
                                        .foregroundColor(.black)
                                        .padding(.bottom, 5)
                                }
                            }
                            .frame(width: whiteWidth, height: 155)
                            .position(x: (CGFloat(index) + 0.5) * whiteWidth, y: 77.5)
                            .onTapGesture { tap(note) }
                    }
                }
                ForEach(first...last, id: \.self) { note in
                    if blackSemitones.contains(note % 12) {
                        Rectangle()
                            .fill(midi.activeNotes.contains(note) ? Color.pink : Color.black)
                            .frame(width: whiteWidth * 0.65, height: 93)
                            .position(x: CGFloat(whiteIndex(note)) * whiteWidth, y: 46.5)
                            .onTapGesture { tap(note) }
                    }
                }
            }
        }
        .frame(height: 155)
    }

    private func whiteIndex(_ note: Int) -> Int {
        (first..<note).filter { !blackSemitones.contains($0 % 12) }.count
    }

    private func tap(_ note: Int) {
        midi.setNote(note, on: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            midi.setNote(note, on: false)
        }
    }
}

struct ContentView: View {
    @StateObject private var midi = PianoMIDI()
    @State private var practiceMode = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("David's Piano Sheet Music Helper")
                    .font(.largeTitle.bold())
                Text("Native iPad edition | MIDI connection test")
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    Button("Check MIDI Inputs") { midi.refreshDevices() }
                        .buttonStyle(.borderedProminent)
                    Button(practiceMode ? "Stop Practice" : "Start Practice") {
                        midi.refreshDevices()
                        if !midi.devices.isEmpty { practiceMode.toggle() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(midi.devices.isEmpty && !practiceMode)
                }

                Text(midi.status)
                    .font(.headline)
                    .foregroundStyle(midi.devices.isEmpty ? .orange : .green)
                Text("Last note played: \(midi.lastNote)")
                Text(practiceMode ? "Practice is listening to MIDI input." : "Practice is not running.")
                    .foregroundStyle(.secondary)

                if !midi.devices.isEmpty {
                    ForEach(midi.devices, id: \.self) { device in
                        Label(device, systemImage: "pianokeys")
                    }
                }
                Text("88-key piano | A0 to C8")
                    .font(.headline)
                PianoKeyboard(midi: midi)
                    .padding(4)
                    .background(Color.gray.opacity(0.3))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                Text("Touch a key to test pink highlighting. Connect the Yamaha MD-BT01 through a compatible Bluetooth MIDI connection, then select Check MIDI Inputs.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
    }
}
