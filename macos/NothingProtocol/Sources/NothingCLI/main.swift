import Foundation
import NothingProtocol

/// Tiny live CLI to test `NothingProtocol` directly with Nothing & CMF earbuds on macOS.
/// Usage:
///   swift run nothing-cli status
///   swift run nothing-cli anc <on|transparency|off|low|mid|high|adaptive>
///   swift run nothing-cli anc-tap
///   swift run nothing-cli bass <off|1|2|3|4|5>
///   swift run nothing-cli low-latency <on|off>
///   swift run nothing-cli ring <left|right|stop>

let args = Array(CommandLine.arguments.dropFirst())
let action = args.first ?? "status"

let client = NothingDeviceClient()
var didExecute = false

func printSummary(_ state: NothingDeviceState) {
    print("────────────────────────────────────────")
    print("Device:   \(state.deviceName ?? "Unknown") (\(state.capabilities?.brand.rawValue.uppercased() ?? "?"))")
    if let fw = state.firmwareVersion {
        print("Firmware: \(fw)")
    }
    var batParts: [String] = []
    if let l = state.battery.left { batParts.append("L: \(l.level)%\(l.isCharging ? "⚡" : "")") }
    if let r = state.battery.right { batParts.append("R: \(r.level)%\(r.isCharging ? "⚡" : "")") }
    if let c = state.battery.caseUnit { batParts.append("Case: \(c.level)%\(c.isCharging ? "⚡" : "")") }
    if let s = state.battery.stereo { batParts.append("Battery: \(s.level)%\(s.isCharging ? "⚡" : "")") }
    print("Battery:  \(batParts.isEmpty ? "reading..." : batParts.joined(separator: " | "))")

    if let nc = state.noiseControl {
        let detail = nc.mode == .anc ? " (\(nc.strength?.rawValue ?? "high"))" : ""
        print("Noise:    \(nc.mode.rawValue.uppercased())\(detail)")
    }
    if let bass = state.bass {
        print("Bass:     \(bass.isEnabled ? "ON (Level \(bass.level ?? 0))" : "OFF")")
    }
    if let presetID = state.eqPresetID, let caps = state.capabilities {
        let label = caps.eq.presets.first(where: { $0.id == presetID })?.label ?? "ID \(presetID)"
        print("EQ:       \(label)")
    }
    if let inEar = state.inEarDetectionEnabled {
        print("In-Ear:   \(inEar ? "ON" : "OFF")")
    }
    if let ll = state.lowLatencyEnabled {
        print("Low Lat.: \(ll ? "ON" : "OFF")")
    }
    print("────────────────────────────────────────")
}

client.onStateChange = { state in
    switch state.connection {
    case .contention(let name, let message):
        print("⚠️  \(name): \(message)")
    case .connected(let name, let addr):
        guard !didExecute else { return }
        // Wait briefly for initial battery/noise replies before executing or printing
        if state.battery.lowestPrimaryLevel != nil || state.firmwareVersion != nil {
            didExecute = true
            print("✓ Connected to \(name) [\(addr)]")
            switch action {
            case "status":
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    printSummary(client.state)
                    client.stop()
                    exit(0)
                }
            case "anc":
                let modeArg = (args.dropFirst().first ?? "on").lowercased()
                switch modeArg {
                case "transparency", "trans": client.setNoiseMode(.transparency)
                case "off": client.setNoiseMode(.off)
                case "low": client.setNoiseMode(.anc, strength: .low)
                case "mid": client.setNoiseMode(.anc, strength: .mid)
                case "adaptive": client.setNoiseMode(.anc, strength: .adaptive)
                default: client.setNoiseMode(.anc, strength: .high)
                }
                print("→ Sent Noise Control: \(modeArg)")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    client.stop()
                    exit(0)
                }
            case "anc-tap":
                print("→ Triggering 1.5s Physical ANC Tap (A2)...")
                client.triggerANCTap(duration: 1.5)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                    print("✓ Restored previous ANC mode.")
                    client.stop()
                    exit(0)
                }
            case "bass":
                let val = (args.dropFirst().first ?? "3").lowercased()
                if val == "off" || val == "0" {
                    client.setBass(enabled: false, level: 1)
                } else {
                    client.setBass(enabled: true, level: Int(val) ?? 3)
                }
                print("→ Sent Bass Enhance: \(val)")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    client.stop()
                    exit(0)
                }
            case "low-latency":
                let on = (args.dropFirst().first ?? "on").lowercased() == "on"
                client.setLowLatency(on)
                print("→ Sent Low Latency: \(on ? "ON" : "OFF")")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    client.stop()
                    exit(0)
                }
            case "ring":
                let target = (args.dropFirst().first ?? "left").lowercased()
                if target == "stop" {
                    client.ring(side: .both, on: false)
                } else if target == "right" {
                    client.ring(side: .right, on: true)
                } else {
                    client.ring(side: .left, on: true)
                }
                print("→ Sent Find My Buds: \(target)")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    client.stop()
                    exit(0)
                }
            default:
                print("Unknown command '\(action)'. Try: status | anc | anc-tap | bass | low-latency | ring")
                client.stop()
                exit(1)
            }
        }
    default:
        break
    }
}

print("Scanning for connected Nothing / CMF Bluetooth audio devices...")
client.start()

DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) {
    if !didExecute {
        print("Timed out waiting for a connected Nothing/CMF device over RFCOMM.")
        print("Tip: Make sure your CMF Buds are connected to Mac Bluetooth and not held open by Nothing X on your phone.")
        client.stop()
        exit(1)
    }
}

RunLoop.main.run()
