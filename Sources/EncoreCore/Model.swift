import Foundation

public enum BudPart: UInt8, CaseIterable, Sendable, Codable { case left = 1, right = 2, chargingCase = 3 }

public struct Battery: Equatable, Sendable {
    public var level: Int
    public var isCharging: Bool
    public init(level: Int, isCharging: Bool) { self.level = level; self.isCharging = isCharging }
}

public enum Wear: Equatable, Sendable {
    case inEar, out, inCase

    init(bits: UInt8) {
        // Bit 0 out of the case, bit 1 in the ear, bit 2 lid open, bit 3 "an earbud fell out"
        self = bits & 0x02 != 0 ? .inEar : bits & 0x01 != 0 ? .out : .inCase
    }
}

public enum NoiseMode: String, CaseIterable, Sendable, Codable {
    case off, transparency, smart, high, medium, low

    /// The bit that selects the mode in a write
    public var writeBit: Int {
        switch self {
        case .off: 0
        case .transparency: 2
        case .high: 4
        case .medium: 5
        case .low: 6
        case .smart: 7
        }
    }

    public var isCancelling: Bool { self != .off && self != .transparency }

    /// Reports name the active kind, so off and transparency come back on other bits than they were written on.
    /// Generic noise cancelling (bit 1) names no level: `level` says which one to show for it
    static func reported(_ mask: UInt32, level: NoiseMode) -> NoiseMode? {
        switch mask {
        case 1 << 0, 1 << 3: .off
        case 1 << 1: level
        case 1 << 2, 1 << 8, 1 << 9: .transparency
        case 1 << 4: .high
        case 1 << 5: .medium
        case 1 << 6: .low
        case 1 << 7: .smart
        default: nil
        }
    }

    var reportBit: Int { self == .off ? 3 : self == .transparency ? 8 : writeBit }
}

/// What a press-and-hold steps through
public struct HoldCycle: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let off = HoldCycle(rawValue: 1)
    public static let cancelling = HoldCycle(rawValue: 2)
    public static let transparency = HoldCycle(rawValue: 4)
    public static let all: HoldCycle = [.off, .cancelling, .transparency]
    public var count: Int { rawValue.nonzeroBitCount }
}

public struct EQBand: Equatable, Sendable, Hashable, Codable {
    public var frequency: Int
    public var gain: Int
    public init(frequency: Int, gain: Int) { self.frequency = frequency; self.gain = gain }
}

public struct EQPreset: Equatable, Sendable, Identifiable {
    public var id: UInt8
    public var name: String
    public var bands: [EQBand]
    public var minimum = -6
    public var maximum = 6
    public init(id: UInt8, name: String, bands: [EQBand], minimum: Int = -6, maximum: Int = 6) {
        self.id = id; self.name = name; self.bands = bands; self.minimum = minimum; self.maximum = maximum
    }
}

public enum GestureKind: UInt8, CaseIterable, Sendable { case single = 1, double, triple, hold, slide }

public enum GestureAction: UInt8, CaseIterable, Sendable {
    case none = 0x00, playPause = 0x01, assistant = 0x03, previous = 0x05, next = 0x06, volume = 0x07
    case noiseControl = 0x08, switchTrack = 0x0A, lowLatency = 0x11
}

public struct GestureSlot: Equatable, Sendable, Hashable {
    public var device: UInt8
    public var button: UInt8
    public var act: UInt8
    public var function: UInt8
    public init(device: UInt8, button: UInt8, act: UInt8, function: UInt8) {
        self.device = device; self.button = button; self.act = act; self.function = function
    }
}

public enum Feature: UInt8, CaseIterable, Sendable {
    case wearDetection = 0x04
    case lowLatency = 0x06
    case dualConnection = 0x11
    case hiRes = 0x18
    case spatial = 0x1B
    case bassBoost = 0x1D
    case gameSound = 0x27
    case gameMode = 0x28
}

public struct ConnectedDevice: Equatable, Sendable, Identifiable {
    /// In written order
    public var address: [UInt8]
    public var name: String
    public var isConnected: Bool
    public var isThisDevice: Bool
    public var isPlaying: Bool
    public var id: [UInt8] { address }
    public init(address: [UInt8], name: String, isConnected: Bool, isThisDevice: Bool, isPlaying: Bool) {
        self.address = address; self.name = name; self.isConnected = isConnected
        self.isThisDevice = isThisDevice; self.isPlaying = isPlaying
    }
}

public enum LinkCodec: UInt8, Sendable {
    case sbc = 1, aac, ldac, aptX, aptXHD, aptXAdaptive, lhdc, lhdcV5
    public var name: String {
        switch self {
        case .sbc: "SBC"
        case .aac: "AAC"
        case .ldac: "LDAC"
        case .aptX: "aptX"
        case .aptXHD: "aptX HD"
        case .aptXAdaptive: "aptX Adaptive"
        case .lhdc: "LHDC"
        case .lhdcV5: "LHDC V5"
        }
    }
}

/// What makes the OPPO Enco Air5 Pro different from its siblings
public enum EncoAir5Pro {
    public static let name = "OPPO Enco Air5 Pro"
    public static let productID: UInt32 = 0x06C410
    public static let services = ["9A070000-D102-11E1-9B23-00025B00A5A5", "0000079A-D102-11E1-9B23-00025B00A5A5", "00001107-D102-11E1-9B23-00025B00A5A5"]
    static let statusQuery: [UInt8] = [0x05, 0x04, 0x0B, 0x11, 0x18, 0x06, 0x1B, 0x1D, 0x27, 0x28, 0x37]
    public static let customBands = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let customPresetLimit = 3
    public static let bassRange = -5...5
    public static let alertVolumeRange = 1...10

    public struct BuiltInPreset: Identifiable, Sendable { public let id: UInt8, name: String, detail: String }
    public static let presets = [
        BuiltInPreset(id: 0, name: "Ultimate Sound", detail: "The default tuning, even across the range"),
        BuiltInPreset(id: 1, name: "Thundering Bass", detail: "More weight in the low end"),
        BuiltInPreset(id: 2, name: "Pure Vocals", detail: "Voices forward, less boom"),
    ]

    public static func actions(for gesture: GestureKind) -> [GestureAction] {
        switch gesture {
        case .single: [.none, .playPause]
        case .double: [.none, .playPause, .previous, .next, .assistant, .lowLatency]
        case .triple: [.none, .previous, .next, .assistant, .lowLatency]
        case .hold: [.none, .noiseControl, .assistant, .lowLatency]
        case .slide: [.none, .volume, .switchTrack]
        }
    }
}

/// Which commands the connected firmware takes, from its handshake reply
public struct Capabilities: Equatable, Sendable {
    private var bits: [UInt8]
    public init(bitmap: [UInt8] = []) { bits = bitmap }
    public func has(bit: Int) -> Bool { bit / 8 < bits.count && bits[bit / 8] & (1 << (bit % 8)) != 0 }
    public var gestures: Bool { has(bit: 3) }
    public var noiseControl: Bool { has(bit: 8) }
    public var presets: Bool { has(bit: 10) }
    public var codec: Bool { has(bit: 17) }
    public var bulkSubscribe: Bool { has(bit: 22) }
    public var deviceList: Bool { has(bit: 29) }
    public var customPresets: Bool { has(bit: 34) }
    public var bassLevel: Bool { has(bit: 38) }
    public var spatialType: Bool { has(bit: 47) }
    public var gameSoundType: Bool { has(bit: 49) }
    public var alertVolume: Bool { has(bit: 57) }
    public var deviceManager: Bool { has(bit: 59) }
    public var isKnown: Bool { !bits.isEmpty }
}

/// Everything the earbuds have told us
public struct BudsState: Equatable, Sendable {
    public var capabilities = Capabilities()
    public var productID: UInt32?
    public var firmware: String?
    public var battery: [BudPart: Battery] = [:]
    public var wear: [BudPart: Wear] = [:]
    public var noise: NoiseMode?
    /// The level chosen last, so turning noise cancelling on returns to it
    public var cancellingLevel: NoiseMode = .smart
    /// What smart noise cancelling picked for the surroundings
    public var smartLevel: NoiseMode?
    public var features: [Feature: Bool] = [:]
    public var preset: UInt8?
    public var customPresets: [EQPreset]?
    public var bassLevel: Int?
    public var alertVolume: Int?
    public var gestures: [GestureSlot] = []
    public var holdCycle: [BudPart: HoldCycle] = [:]
    public var devices: [ConnectedDevice] = []
    public var codec: LinkCodec?
    public init() {}

    /// Low latency sits on a different switch on firmware that has game sound types
    public var gameFeature: Feature { capabilities.gameSoundType ? .gameMode : .lowLatency }

    public func action(_ gesture: GestureKind, on part: BudPart) -> GestureAction? {
        guard let slot = gestures.first(where: { $0.device == part.rawValue && $0.act == gesture.rawValue && $0.button != 6 && $0.function != 0 })
            ?? gestures.first(where: { $0.device == part.rawValue && $0.act == gesture.rawValue && $0.button != 6 }) else { return nil }
        return GestureAction(rawValue: slot.function)
    }

    /// The lower of the two earbuds: the one that ends the listening session
    public var lowestBud: (part: BudPart, battery: Battery)? {
        [BudPart.left, .right].compactMap { part in battery[part].map { (part, $0) } }.min { $0.1.level < $1.1.level }
    }
}
