import Foundation

enum ControllerShortcut: String, CaseIterable, Hashable {
    case menu = "Hollow Menu"
    case pause = "Hollow Pause or Resume"
    case fastForward = "Hollow Toggle 2× Speed"
    case mute = "Hollow Toggle Mute"
    case touchControls = "Hollow Toggle Touch Controls"
}

enum HoldSpeedInput: String, CaseIterable {
    case slow = "Hollow Hold Slow Motion"
    case fast = "Hollow Hold Fast Forward"

    func speed(relativeTo base: Double) -> Double {
        switch self {
        case .slow: return max(0.25, base / 2)
        case .fast: return min(3, base * 2)
        }
    }
}

struct HeldPlaybackSpeed {
    private var base: Double?
    private var applied: Double?

    mutating func update(_ input: HoldSpeedInput?, read: () -> Double?, write: (Double) -> Double?) {
        guard let current = read(), (0.25...3).contains(current) else {
            base = nil
            applied = nil
            return
        }
        if let input {
            if current != applied { base = current }
            let next = input.speed(relativeTo: base ?? current)
            applied = next == current ? current : write(next)
        } else {
            if let base, current == applied, base != current { _ = write(base) }
            base = nil
            applied = nil
        }
    }
}

struct ControllerShortcutEdges {
    private var held: Set<ControllerShortcut>?

    mutating func reset() { held = nil }

    mutating func presses(_ current: Set<ControllerShortcut>) -> Set<ControllerShortcut> {
        let pressed = held.map { current.subtracting($0) } ?? []
        held = current
        return pressed
    }
}

struct ControllerWheelMotion {
    private var direction = 0
    private var remainder = 0.0

    mutating func reset() { direction = 0; remainder = 0 }

    mutating func steps(tilt: Double, elapsed: Double, rate: Double, reverse: Bool) -> Int {
        guard tilt.isFinite, elapsed.isFinite, rate.isFinite, tilt != 0 else {
            reset()
            return 0
        }
        let nextDirection = (tilt < 0 ? 1 : -1) * (reverse ? -1 : 1)
        if direction != nextDirection {
            direction = nextDirection
            remainder = 0
            return direction
        }
        remainder += min(1, abs(tilt)) * min(0.05, max(0, elapsed)) * min(30, max(2, rate))
        let count = Int(remainder)
        remainder -= Double(count)
        return count * direction
    }
}

struct ControllerProfile: Codable, Equatable {
    var enabled = false
    var bindings: [String: String] = [:]
    var leftMode = "gamepad"
    var rightMode = "gamepad"
    var deadzone = 0.18
    var mouseSpeed = 700.0
    var wheelRate: Double?
    var reverseWheel: Bool?
    var hideTouchOnInput: Bool?
    var forwardRumble: Bool?
    var leftCurve: String?
    var rightCurve: String?
    static let defaults = ["A":"Pad A", "B":"Pad B", "X":"Pad X", "Y":"Pad Y", "L1":"Pad L1", "R1":"Pad R1", "L2":"Pad L2", "R2":"Pad R2", "Menu":"Pad Start", "Options":"Pad Select", "L3":"Pad L3", "R3":"Pad R3", "Up":"Pad Up", "Down":"Pad Down", "Left":"Pad Left", "Right":"Pad Right", "Left Stick Up":"W", "Left Stick Down":"S", "Left Stick Left":"A", "Left Stick Right":"D", "Right Stick Up":"Up", "Right Stick Down":"Down", "Right Stick Left":"Left", "Right Stick Right":"Right"]
    var mouseEnabled: Bool { enabled && (leftMode == "mouse" || rightMode == "mouse") }
    var usesWheel: Bool { leftMode == "wheel" || rightMode == "wheel" }
    func target(_ name: String) -> String { bindings[name] ?? Self.defaults[name] ?? "None" }
    mutating func constrain() {
        let modes = ["gamepad", "keys", "mouse", "wheel", "off"]
        if !modes.contains(leftMode) { leftMode = "gamepad" }
        if !modes.contains(rightMode) { rightMode = "gamepad" }
        deadzone = deadzone.isFinite ? min(0.6, max(0.05, deadzone)) : 0.18
        mouseSpeed = mouseSpeed.isFinite ? min(2000, max(100, mouseSpeed)) : 700
        if let rate = wheelRate { wheelRate = rate.isFinite ? min(30, max(2, rate)) : 12 }
        if let leftCurve, !["linear", "gentle", "aggressive"].contains(leftCurve) { self.leftCurve = nil }
        if let rightCurve, !["linear", "gentle", "aggressive"].contains(rightCurve) { self.rightCurve = nil }
        var checked: [String:String] = [:]
        for (name,target) in bindings.sorted(by: { $0.key < $1.key }).prefix(96) {
            let trimmed=String(target.trimmingCharacters(in: .whitespaces).prefix(32))
            checked[String(name.prefix(160))] = trimmed.isEmpty ? "None" : trimmed
        }
        bindings=checked
    }
    func stick(_ x: Double, _ y: Double, curve: String? = nil) -> (Double, Double) {
        guard x.isFinite, y.isFinite else { return (0,0) }
        let length = hypot(x,y)
        guard length > deadzone else { return (0,0) }
        let linear = min(1, (length-deadzone)/(1-deadzone))
        let strength = curve == "gentle" ? linear * linear : (curve == "aggressive" ? sqrt(linear) : linear)
        return (x/length*strength,y/length*strength)
    }
}
