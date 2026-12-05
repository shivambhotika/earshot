import Foundation

public enum DeviceBrand: String, Equatable, Sendable {
    case nothing
    case cmf
}

/// Physical input mechanism on the connected earbuds/headphones so UI & TTS prompts stay 100% contextual.
public enum HardwareControlStyle: String, Equatable, Sendable {
    /// CMF Buds / Buds Pro / Buds 2 / 2a / 2 Plus / Clip Pro — touch tap surface
    case tap
    /// CMF Buds Pro 2 / Neckband Pro — touch tap + physical Smart Dial
    case tapAndDial
    /// Nothing Ear (1/2/2024/3/a/3a/stick/open) — stem pinch
    case pinch
    /// Nothing Headphone (1/a/Pro) / CMF Headphone Pro — physical buttons/roller
    case button

    public var approveGestureLabel: String {
        switch self {
        case .tap: return "Double-tap"
        case .tapAndDial: return "Double-tap or press dial"
        case .pinch: return "Double-pinch"
        case .button: return "Double-press"
        }
    }

    public var denyGestureLabel: String {
        switch self {
        case .tap: return "Triple-tap"
        case .tapAndDial: return "Triple-tap"
        case .pinch: return "Triple-pinch"
        case .button: return "Triple-press"
        }
    }

    public var shortControlBadge: String {
        switch self {
        case .tap: return "2× TAP APPROVE • 3× TAP DENY"
        case .tapAndDial: return "2× TAP / DIAL APPROVE • 3× DENY"
        case .pinch: return "2× PINCH APPROVE • 3× PINCH DENY"
        case .button: return "2× PRESS APPROVE • 3× PRESS DENY"
        }
    }

    public var shortModeTitle: String {
        switch self {
        case .tap, .tapAndDial: return "TTS + TAP"
        case .pinch: return "TTS + PINCH"
        case .button: return "TTS + BTN"
        }
    }
}

public enum RingStyle: String, Equatable, Sendable {
    case buds
    case headphone
    case single
}

public enum EQCommandStyle: String, Equatable, Sendable {
    /// Nothing devices (`0xC01F` / `0xF010`)
    case eq
    /// CMF devices (`0xC050` / `0xF01D`)
    case listeningMode
}

public struct EQPreset: Equatable, Sendable, Identifiable {
    public let id: UInt8
    public let key: String
    public let label: String

    public init(id: UInt8, key: String, label: String) {
        self.id = id
        self.key = key
        self.label = label
    }
}

public struct EQCapabilities: Equatable, Sendable {
    public let style: EQCommandStyle
    public let presets: [EQPreset]
    public let customPresetID: UInt8?
    public let trebleHz: Float

    public init(style: EQCommandStyle, presets: [EQPreset], customPresetID: UInt8?, trebleHz: Float) {
        self.style = style
        self.presets = presets
        self.customPresetID = customPresetID
        self.trebleHz = trebleHz
    }
}

public enum DualConnectionSupport: String, Equatable, Sendable {
    case none
    case supported
    /// Switching Dual Connection restarts the earbuds (e.g., CMF Buds, CMF Buds Pro 2, Ear (2)).
    case supportedWithRestart
}

public struct DeviceCapabilities: Equatable, Sendable {
    public let modelName: String
    public let brand: DeviceBrand
    public let supportsANC: Bool
    public let supportsTransparency: Bool
    public let ancStrengths: [ANCStrength]
    public let supportsAdaptiveANC: Bool
    public let bassSteps: Int
    public let supportsInEarDetection: Bool
    public let supportsLowLatency: Bool
    public let ringStyle: RingStyle
    public let eq: EQCapabilities
    public let spatialModes: [SpatialAudioMode]
    public let dualConnection: DualConnectionSupport
    public let hasSmartDial: Bool
    public let controlStyle: HardwareControlStyle
    /// Strictly `false` until unsolicited wear-status frames are verified on real hardware.
    public let wearStatusVerified: Bool
    /// Cited from `yashraut362/nothing-x-mac/web/core/commands.js:decodeDualList` (default `false`).
    public let dualListVerified: Bool
    /// Cited from `yashraut362/nothing-x-mac/web/core/commands.js:encodeDualConnect` (default `false`).
    public let dualConnectVerified: Bool
    /// Cited from `yashraut362/nothing-x-mac/web/core/commands.js:decodeGestures` (default `false`).
    public let gestureReadVerified: Bool
    /// Cited from `yashraut362/nothing-x-mac/web/core/commands.js:encodeGesture` (default `false` — read-only until verified per model).
    public let gestureWriteVerified: Bool

    public init(
        modelName: String,
        brand: DeviceBrand,
        supportsANC: Bool,
        supportsTransparency: Bool,
        ancStrengths: [ANCStrength],
        supportsAdaptiveANC: Bool,
        bassSteps: Int,
        supportsInEarDetection: Bool,
        supportsLowLatency: Bool = true,
        ringStyle: RingStyle,
        eq: EQCapabilities,
        spatialModes: [SpatialAudioMode] = [],
        dualConnection: DualConnectionSupport,
        hasSmartDial: Bool = false,
        controlStyle: HardwareControlStyle? = nil,
        wearStatusVerified: Bool = false,
        dualListVerified: Bool = false,
        dualConnectVerified: Bool = false,
        gestureReadVerified: Bool = false,
        gestureWriteVerified: Bool = false
    ) {
        self.modelName = modelName
        self.brand = brand
        self.supportsANC = supportsANC
        self.supportsTransparency = supportsTransparency
        self.ancStrengths = ancStrengths
        self.supportsAdaptiveANC = supportsAdaptiveANC
        self.bassSteps = bassSteps
        self.supportsInEarDetection = supportsInEarDetection
        self.supportsLowLatency = supportsLowLatency
        self.ringStyle = ringStyle
        self.eq = eq
        self.spatialModes = spatialModes
        self.dualConnection = dualConnection
        self.hasSmartDial = hasSmartDial
        self.wearStatusVerified = wearStatusVerified
        self.dualListVerified = dualListVerified
        self.dualConnectVerified = dualConnectVerified
        self.gestureReadVerified = gestureReadVerified
        self.gestureWriteVerified = gestureWriteVerified
        if let controlStyle {
            self.controlStyle = controlStyle
        } else if ringStyle == .headphone {
            self.controlStyle = hasSmartDial ? .tapAndDial : .button
        } else if hasSmartDial {
            self.controlStyle = .tapAndDial
        } else if brand == .cmf {
            self.controlStyle = .tap
        } else {
            self.controlStyle = .pinch
        }
    }
}

/// Complete registry of Nothing & CMF audio models and their hardware capabilities.
/// Capability bitmasks & presets referenced from `ear-web` and `nothing-x-mac`.
public enum DeviceCatalog {
    private static let nothingPresets: [EQPreset] = [
        EQPreset(id: 0, key: "balanced", label: "Balanced"),
        EQPreset(id: 3, key: "moreBass", label: "More Bass"),
        EQPreset(id: 2, key: "moreTreble", label: "More Treble"),
        EQPreset(id: 1, key: "voice", label: "Voice")
    ]

    private static let cmfPresets: [EQPreset] = [
        EQPreset(id: 3, key: "pop", label: "Pop"),
        EQPreset(id: 1, key: "rock", label: "Rock"),
        EQPreset(id: 5, key: "classical", label: "Classical"),
        EQPreset(id: 2, key: "electronic", label: "Electronic"),
        EQPreset(id: 4, key: "vocals", label: "Vocals")
    ]

    private static func eqProfile(_ kind: String, trebleHz: Float) -> EQCapabilities {
        switch kind {
        case "nothing":
            return EQCapabilities(
                style: .eq,
                presets: nothingPresets + [EQPreset(id: 5, key: "custom", label: "Custom")],
                customPresetID: 5,
                trebleHz: trebleHz
            )
        case "nothingNoCustom":
            return EQCapabilities(
                style: .eq,
                presets: nothingPresets,
                customPresetID: nil,
                trebleHz: trebleHz
            )
        case "headphonePro":
            return EQCapabilities(
                style: .eq,
                presets: nothingPresets + [
                    EQPreset(id: 7, key: "detail", label: "More Detail"),
                    EQPreset(id: 5, key: "custom", label: "Custom")
                ],
                customPresetID: 5,
                trebleHz: trebleHz
            )
        case "cmf":
            return EQCapabilities(
                style: .listeningMode,
                presets: [EQPreset(id: 0, key: "dirac", label: "Dirac Opteo")]
                    + cmfPresets
                    + [EQPreset(id: 6, key: "custom", label: "Custom")],
                customPresetID: 6,
                trebleHz: trebleHz
            )
        case "cmfNoDirac":
            return EQCapabilities(
                style: .listeningMode,
                presets: cmfPresets + [EQPreset(id: 6, key: "custom", label: "Custom")],
                customPresetID: 6,
                trebleHz: trebleHz
            )
        case "cmfDirac7":
            return EQCapabilities(
                style: .listeningMode,
                presets: [EQPreset(id: 7, key: "dirac", label: "Dirac Opteo")]
                    + cmfPresets
                    + [EQPreset(id: 6, key: "custom", label: "Custom")],
                customPresetID: 6,
                trebleHz: trebleHz
            )
        default:
            return eqProfile("nothing", trebleHz: trebleHz)
        }
    }

    /// All known Nothing & CMF models, sorted longest-name-first so "CMF Buds 2 Plus" matches before "CMF Buds".
    public static let allModels: [DeviceCapabilities] = [
        // Nothing Over-Ear
        DeviceCapabilities(
            modelName: "Nothing Headphone (1) Pro", brand: .nothing,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 0, supportsInEarDetection: true, ringStyle: .headphone,
            eq: eqProfile("headphonePro", trebleHz: 3500), dualConnection: .supported
        ),
        DeviceCapabilities(
            modelName: "Nothing Headphone (1)", brand: .nothing,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 5, supportsInEarDetection: true, ringStyle: .headphone,
            eq: eqProfile("nothing", trebleHz: 3500), spatialModes: [.off, .headTracked, .fixed], dualConnection: .supported
        ),
        DeviceCapabilities(
            modelName: "Nothing Headphone (a)", brand: .nothing,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 3, supportsInEarDetection: false, ringStyle: .headphone,
            eq: eqProfile("nothing", trebleHz: 3500), spatialModes: [.off, .concert, .theatre, .game], dualConnection: .supported
        ),
        // Nothing TWS
        DeviceCapabilities(
            modelName: "Nothing Ear (open)", brand: .nothing,
            supportsANC: false, supportsTransparency: false, ancStrengths: [], supportsAdaptiveANC: false,
            bassSteps: 0, supportsInEarDetection: false, ringStyle: .buds,
            eq: eqProfile("nothing", trebleHz: 3400), dualConnection: .supported
        ),
        DeviceCapabilities(
            modelName: "Nothing Ear (3a)", brand: .nothing,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 0, supportsInEarDetection: true, ringStyle: .buds,
            eq: eqProfile("nothing", trebleHz: 3400), spatialModes: [.off, .fixed], dualConnection: .supported
        ),
        DeviceCapabilities(
            modelName: "Nothing Ear (a)", brand: .nothing,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 5, supportsInEarDetection: true, ringStyle: .buds,
            eq: eqProfile("nothing", trebleHz: 3400), dualConnection: .supported
        ),
        DeviceCapabilities(
            modelName: "Nothing Ear (3)", brand: .nothing,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 5, supportsInEarDetection: true, ringStyle: .buds,
            eq: eqProfile("nothing", trebleHz: 3400), spatialModes: [.off, .fixed], dualConnection: .supported
        ),
        DeviceCapabilities(
            modelName: "Nothing ear (1)", brand: .nothing,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .high], supportsAdaptiveANC: false,
            bassSteps: 0, supportsInEarDetection: true, ringStyle: .single,
            eq: eqProfile("nothingNoCustom", trebleHz: 3400), dualConnection: .none
        ),
        DeviceCapabilities(
            modelName: "Ear (Stick)", brand: .nothing,
            supportsANC: false, supportsTransparency: false, ancStrengths: [], supportsAdaptiveANC: false,
            bassSteps: 0, supportsInEarDetection: true, ringStyle: .buds,
            eq: eqProfile("nothing", trebleHz: 3500), dualConnection: .none
        ),
        DeviceCapabilities(
            modelName: "Nothing Ear", brand: .nothing,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 5, supportsInEarDetection: true, ringStyle: .buds,
            eq: eqProfile("nothing", trebleHz: 3400), dualConnection: .supported
        ),
        DeviceCapabilities(
            modelName: "Ear (2)", brand: .nothing,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 0, supportsInEarDetection: true, ringStyle: .buds,
            eq: eqProfile("nothing", trebleHz: 3400), dualConnection: .supportedWithRestart
        ),
        // CMF Lineup
        DeviceCapabilities(
            modelName: "CMF Headphone Pro", brand: .cmf,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 0, supportsInEarDetection: false, ringStyle: .headphone,
            eq: eqProfile("cmfNoDirac", trebleHz: 3500), spatialModes: [.off, .concert, .theatre, .game], dualConnection: .supported
        ),
        DeviceCapabilities(
            modelName: "CMF Buds 2 Plus", brand: .cmf,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 5, supportsInEarDetection: true, ringStyle: .buds,
            eq: eqProfile("cmfNoDirac", trebleHz: 6900), spatialModes: [.off, .fixed], dualConnection: .supported,
            dualListVerified: true, dualConnectVerified: true, gestureReadVerified: true
        ),
        DeviceCapabilities(
            modelName: "CMF Buds Pro 2", brand: .cmf,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 5, supportsInEarDetection: true, ringStyle: .buds,
            eq: eqProfile("cmf", trebleHz: 6900), spatialModes: [.off, .fixed], dualConnection: .supportedWithRestart,
            hasSmartDial: true,
            dualListVerified: true, dualConnectVerified: true, gestureReadVerified: true
        ),
        DeviceCapabilities(
            modelName: "CMF Clip Pro", brand: .cmf,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 3, supportsInEarDetection: false, ringStyle: .buds,
            eq: eqProfile("cmfNoDirac", trebleHz: 3400), spatialModes: [.off, .fixed], dualConnection: .supported
        ),
        DeviceCapabilities(
            modelName: "Neckband Pro", brand: .cmf,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 5, supportsInEarDetection: false, ringStyle: .headphone,
            eq: eqProfile("nothing", trebleHz: 6900), spatialModes: [.off, .fixed], dualConnection: .supportedWithRestart,
            hasSmartDial: true
        ),
        DeviceCapabilities(
            modelName: "CMF Buds 2a", brand: .cmf,
            supportsANC: true, supportsTransparency: true, ancStrengths: [], supportsAdaptiveANC: false,
            bassSteps: 5, supportsInEarDetection: false, ringStyle: .buds,
            eq: eqProfile("cmfDirac7", trebleHz: 6900), dualConnection: .supported
        ),
        DeviceCapabilities(
            modelName: "CMF Buds 2", brand: .cmf,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: true,
            bassSteps: 5, supportsInEarDetection: true, ringStyle: .buds,
            eq: eqProfile("cmf", trebleHz: 6900), spatialModes: [.off, .fixed], dualConnection: .supported,
            dualListVerified: true, dualConnectVerified: true, gestureReadVerified: true
        ),
        DeviceCapabilities(
            modelName: "CMF Buds", brand: .cmf,
            supportsANC: true, supportsTransparency: true, ancStrengths: [], supportsAdaptiveANC: false,
            bassSteps: 5, supportsInEarDetection: true, ringStyle: .buds,
            eq: eqProfile("cmf", trebleHz: 6900), dualConnection: .supportedWithRestart,
            dualListVerified: true, dualConnectVerified: true, gestureReadVerified: true
        ),
        DeviceCapabilities(
            modelName: "Buds Pro", brand: .cmf,
            supportsANC: true, supportsTransparency: true, ancStrengths: [.low, .mid, .high], supportsAdaptiveANC: false,
            bassSteps: 0, supportsInEarDetection: true, ringStyle: .buds,
            eq: eqProfile("nothing", trebleHz: 3400), dualConnection: .none
        )
    ].sorted { $0.modelName.count > $1.modelName.count }

    /// Generic fallback for renamed or future Nothing/CMF devices.
    public static let genericFallback = DeviceCapabilities(
        modelName: "Nothing / CMF Audio",
        brand: .nothing,
        supportsANC: true,
        supportsTransparency: true,
        ancStrengths: [.low, .mid, .high],
        supportsAdaptiveANC: true,
        bassSteps: 5,
        supportsInEarDetection: true,
        ringStyle: .buds,
        eq: eqProfile("nothing", trebleHz: 3400),
        dualConnection: .supported
    )

    /// Matches a Bluetooth advertised name to its hardware capability profile.
    public static func capabilities(forDeviceName name: String) -> DeviceCapabilities {
        let lower = name.lowercased()
        if let match = allModels.first(where: { lower.contains($0.modelName.lowercased()) }) {
            return match
        }
        if lower.contains("cmf") {
            return DeviceCapabilities(
                modelName: name.isEmpty ? "CMF Audio" : name,
                brand: .cmf,
                supportsANC: true,
                supportsTransparency: true,
                ancStrengths: [.low, .mid, .high],
                supportsAdaptiveANC: true,
                bassSteps: 5,
                supportsInEarDetection: true,
                ringStyle: .buds,
                eq: eqProfile("cmf", trebleHz: 6900),
                dualConnection: .supported
            )
        }
        return genericFallback
    }
}
