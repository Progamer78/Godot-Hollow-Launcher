import Foundation
import CoreGraphics

struct JoystickControl: Codable, Equatable, Identifiable {
    var identifier: UUID?
    var zone: String?
    var id: UUID { identifier ?? UUID(uuidString:"00000000-0000-0000-0000-000000000001")! }
    var mode = "fixed"
    var x = 0.2
    var y = 0.76
    var diameter = 128.0
    var deadzone = 0.18
    var up = "Up"
    var down = "Down"
    var left = "Left"
    var right = "Right"
    var output: String?
    var axis: Int?
    var sprintKey: String?
    var doubleTapKey: String?

    func analog(dx: Double, dy: Double) -> (Double, Double) {
        guard dx.isFinite, dy.isFinite else { return (0, 0) }
        let length = hypot(dx, dy)
        guard length > deadzone else { return (0, 0) }
        let strength = min(1, (length - deadzone) / (1 - deadzone))
        return (dx / length * strength, dy / length * strength)
    }

    mutating func constrain() {
        if !["fixed", "floating"].contains(mode) { mode = "fixed" }
        if output != "gamepad" { output = nil }
        // nil is the persisted legacy/default left stick. Keep it unset so
        // saving an otherwise valid layout does not change its identity.
        if let selectedAxis = axis, ![0, 2].contains(selectedAxis) { axis = 0 }
        x = x.isFinite ? min(1, max(0, x)) : 0.2
        y = y.isFinite ? min(1, max(0, y)) : 0.76
        diameter = diameter.isFinite ? min(220, max(90, diameter)) : 128
        deadzone = deadzone.isFinite ? min(0.5, max(0.08, deadzone)) : 0.18
        if let zone=zone, !["full","left","right"].contains(zone) { self.zone=nil }
        up=String(up.trimmingCharacters(in:.whitespacesAndNewlines).prefix(32)); if up.isEmpty { up="Up" }
        down=String(down.trimmingCharacters(in:.whitespacesAndNewlines).prefix(32)); if down.isEmpty { down="Down" }
        left=String(left.trimmingCharacters(in:.whitespacesAndNewlines).prefix(32)); if left.isEmpty { left="Left" }
        right=String(right.trimmingCharacters(in:.whitespacesAndNewlines).prefix(32)); if right.isEmpty { right="Right" }
        sprintKey = ControlKeys.sanitized(sprintKey)
        doubleTapKey = ControlKeys.sanitized(doubleTapKey)
    }

    // Values are relative to the stick radius. A radial deadzone prevents
    // jitter, while angular thresholds allow both cardinal and diagonal input.
    func keys(dx: Double, dy: Double) -> Set<String> {
        guard dx.isFinite, dy.isFinite else { return [] }
        let length = hypot(dx, dy)
        guard length > deadzone else { return [] }
        var result = Set<String>()
        if dx / length < -0.38 { result.insert(left) }
        if dx / length > 0.38 { result.insert(right) }
        if dy / length < -0.38 { result.insert(up) }
        if dy / length > 0.38 { result.insert(down) }
        return result
    }
}

struct GameScreenFit: Codable, Equatable {
    enum Edges: String, Codable, CaseIterable {
        case automatic, safeArea, fullScreen
        var title: String {
            switch self {
            case .automatic: return "Automatic"
            case .safeArea: return "Keep Inside Safe Area"
            case .fullScreen: return "Use All Screen Edges"
            }
        }
    }
    enum Aspect: String, Codable, CaseIterable {
        case automatic, game, screen, wide, landscape, standard, classic, square, portrait
        var title: String {
            switch self {
            case .automatic: return "Automatic"
            case .game: return "Game’s Aspect Ratio"
            case .screen: return "Fill Available Space"
            case .wide: return "21:9"
            case .landscape: return "16:9"
            case .standard: return "16:10"
            case .classic: return "4:3"
            case .square: return "1:1"
            case .portrait: return "9:16"
            }
        }
        func ratio(gameAspect: Double, portrait: Bool) -> Double? {
            let native = gameAspect.isFinite && gameAspect > 0 ? gameAspect : 16.0 / 9.0
            switch self {
            case .automatic: return portrait ? native : nil
            case .game: return native
            case .screen: return nil
            case .wide: return 21.0 / 9.0
            case .landscape: return 16.0 / 9.0
            case .standard: return 16.0 / 10.0
            case .classic: return 4.0 / 3.0
            case .square: return 1
            case .portrait: return 9.0 / 16.0
            }
        }
    }
    var edges: Edges = .automatic
    var aspect: Aspect = .automatic
    var scale = 1.0
    var margin = 0.0

    mutating func constrain() {
        scale = scale.isFinite ? min(1, max(0.6, scale)) : 1
        margin = margin.isFinite ? min(48, max(0, margin)) : 0
    }
}

enum GameViewport {
    static func layout(in bounds: CGRect, safeArea: CGRect, gameAspect: Double, settings: GameScreenFit) -> CGRect {
        guard bounds.width > 0, bounds.height > 0, bounds.width.isFinite, bounds.height.isFinite else { return .zero }
        var fit = settings
        fit.constrain()
        let portrait = bounds.height > bounds.width
        let safe = bounds.intersection(safeArea)
        let useSafeArea = fit.edges == .safeArea || (fit.edges == .automatic && (portrait || fit.margin > 0))
        let area = useSafeArea && !safe.isEmpty && !safe.isNull ? safe : bounds
        let margin = min(CGFloat(fit.margin), max(0, (min(area.width, area.height) - 1) / 2))
        let padded = area.insetBy(dx: margin, dy: margin)
        var width = padded.width
        var height = padded.height
        if let ratio = fit.aspect.ratio(gameAspect: gameAspect, portrait: portrait) {
            width = min(width, height * CGFloat(ratio))
            height = min(height, padded.width / CGFloat(ratio))
        }
        width *= CGFloat(fit.scale)
        height *= CGFloat(fit.scale)
        return CGRect(x: padded.midX - width / 2, y: padded.midY - height / 2, width: width, height: height)
    }

    static func frame(width: Double, height: Double, aspect: Double) -> (x: Double, y: Double, width: Double, height: Double) {
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let result = layout(in: bounds, safeArea: bounds, gameAspect: aspect, settings: GameScreenFit())
        return (Double(result.minX), Double(result.minY), Double(result.width), Double(result.height))
    }
}

struct ControlButton: Codable, Identifiable, Equatable {
    var id = UUID()
    var label: String
    var key: String
    // Fractions of the available control area survive rotation and resizing.
    var x: Double
    var y: Double
    var width: Double = 68
    var height: Double = 52
    var behavior: String?
    var combo: [String]?
    var repeatHz: Double?
    var doubleTapKey: String?
    var wheelKeys: [String]?
    var macro: [ControlMacroStep]?

    mutating func constrain() {
        x = x.isFinite ? min(1, max(0, x)) : 0.5
        y = y.isFinite ? min(1, max(0, y)) : 0.5
        width = width.isFinite ? min(160, max(44, width)) : 68
        height = height.isFinite ? min(120, max(44, height)) : 52
        label = String(label.prefix(24))
        key = String(key.prefix(32))
        if key.isEmpty { key = "Space" }
        if !["toggle", "repeat", "wheel", "macro"].contains(behavior ?? "") { behavior = nil }
        if let rate = repeatHz { repeatHz = rate.isFinite ? min(30, max(5, rate)) : 8 }
        doubleTapKey = ControlKeys.sanitized(doubleTapKey)
        wheelKeys = wheelKeys.map {
            var keys = Array($0.prefix(8)).map { ControlKeys.sanitized($0) ?? "None" }
            while keys.count < 4 { keys.append("None") }
            return keys
        }
        macro = macro.map { Array($0.prefix(8)).compactMap { step in
            ControlKeys.sanitized(step.key).map { ControlMacroStep(key: $0, waitMS: min(2000, max(0, step.waitMS))) }
        } }
        if let keys = combo { combo = Array(Set(keys.map { String($0.trimmingCharacters(in: .whitespaces).prefix(32)) }.filter { !$0.isEmpty })).sorted().prefix(4).map { $0 } }
        if HoldSpeedInput(rawValue: key) != nil { behavior = nil; combo = nil }
    }
}

struct ControlMacroStep: Codable, Equatable {
    var key: String
    var waitMS: Int
}

struct ControlProfile: Codable, Equatable {
    var buttons: [ControlButton]
    var mouseEnabled = false
    var mouseMode = "trackpad"
    var mouseSensitivity = 1.0
    var joystick: JoystickControl?
    var additionalJoysticks: [JoystickControl]?
    var controller: ControllerProfile?
    var gestures: TouchGestures?
    var sticks: [JoystickControl] { (joystick.map { [$0] } ?? []) + (additionalJoysticks ?? []) }
    var opacity: Double?
    var highContrast: Bool?
    var haptics: Bool?
    var hapticStyle: String?
    var effectiveHapticStyle: String { hapticStyle ?? (haptics == true ? "light" : "off") }

    static let presetNames = ["Platformer", "RPG - WASD", "Analog gamepad", "Visual novel", "Mouse / trackpad", "3D - WASD + camera", "3D - Analog + camera", "Touch / physical controller"]
    mutating func setMouseEnabled(_ enabled: Bool) {
        mouseEnabled = enabled
        if enabled {
            if joystick?.mode == "floating" { joystick?.mode = "fixed" }
            additionalJoysticks = additionalJoysticks.map { values in
                values.map { value in
                    var stick = value
                    if stick.mode == "floating" { stick.mode = "fixed" }
                    return stick
                }
            }
        }
    }
    static func preset(_ name: String) -> ControlProfile {
        var value = legacy(directions: name == "RPG - WASD" ? "wasd" : "arrows", extras: "Space,Shift")
        if name == "Analog gamepad" {
            var stick = JoystickControl(); stick.output = "gamepad"; value.joystick = stick
            value.buttons = [ControlButton(label: "A", key: "Pad A", x: 0.86, y: 0.85), ControlButton(label: "B", key: "Pad B", x: 0.95, y: 0.65), ControlButton(label: "Start", key: "Pad Start", x: 0.6, y: 0.9)]
        } else if name == "Visual novel" {
            value.buttons = [ControlButton(label: "Next", key: "Enter", x: 0.9, y: 0.85), ControlButton(label: "Menu", key: "Escape", x: 0.1, y: 0.85), ControlButton(label: "Skip", key: "Control", x: 0.1, y: 0.65, behavior: "toggle")]
        } else if name == "Mouse / trackpad" {
            value.mouseEnabled = true
            value.buttons = [ControlButton(label: "Left", key: "Mouse Left", x: 0.82, y: 0.86), ControlButton(label: "Right", key: "Mouse Right", x: 0.95, y: 0.86), ControlButton(label: "Back", key: "Escape", x: 0.1, y: 0.86)]
        } else if name.hasPrefix("3D -") {
            var stick = JoystickControl(); stick.x = 0.17; stick.y = 0.76
            stick.up = "W"; stick.down = "S"; stick.left = "A"; stick.right = "D"
            if name == "3D - Analog + camera" { stick.output = "gamepad" }
            value.joystick = stick; value.mouseEnabled = true; value.mouseMode = "trackpad"
            var gestures = TouchGestures(); gestures.cameraLook = "right"; gestures.cameraButton = "none"; value.gestures = gestures
            value.buttons = [ControlButton(label: "Jump", key: name == "3D - Analog + camera" ? "Pad A" : "Space", x: 0.88, y: 0.82), ControlButton(label: "Use", key: name == "3D - Analog + camera" ? "Pad X" : "E", x: 0.88, y: 0.61), ControlButton(label: "Menu", key: "Escape", x: 0.10, y: 0.13)]
        } else if name == "Touch / physical controller" {
            value.buttons = []; value.joystick = nil; value.mouseEnabled = false
        }
        return value
    }

    static func legacy(directions: String, extras: String, areaWidth: Double = 700, areaHeight: Double = 300) -> ControlProfile {
        let keys = directions == "wasd" ? ["W", "A", "S", "D"] : ["Up", "Left", "Down", "Right"]
        var buttons = [
            ControlButton(label: "↑", key: keys[0], x: 0.14, y: 0.68),
            ControlButton(label: "←", key: keys[1], x: 0.05, y: 0.88),
            ControlButton(label: "↓", key: keys[2], x: 0.14, y: 0.88),
            ControlButton(label: "→", key: keys[3], x: 0.23, y: 0.88),
            ControlButton(label: "Cancel", key: "Escape", x: 0.76, y: 0.88),
            ControlButton(label: "Confirm", key: "Enter", x: 0.91, y: 0.88)
        ]
        let additional = Array(Set(extras.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })).sorted().prefix(6)
        for (index, key) in additional.enumerated() where !key.isEmpty {
            buttons.append(ControlButton(label: key, key: key, x: 0.94 - Double(index % 3) * 0.13, y: index < 3 ? 0.64 : 0.43))
        }
        // Start with a compact, non-overlapping pad on either phone orientation.
        // The game view supplies its actual safe-area canvas before first use.
        let width = max(1, areaWidth), height = max(1, areaHeight)
        let padX = 84.0, bottom = max(26, height - 30)
        let points = [(padX, bottom - 58), (padX - 58, bottom), (padX, bottom), (padX + 58, bottom),
                      (width - 116, bottom), (width - 36, bottom)]
        for index in buttons.indices {
            let point = index < 6 ? points[index] : (width - 36 - Double((index - 6) % 3) * 78, bottom - 66 - Double((index - 6) / 3) * 60)
            buttons[index].x = point.0 / width
            buttons[index].y = point.1 / height
            if index < 4 { buttons[index].width = 52 }
            buttons[index].constrain()
        }
        return ControlProfile(buttons: buttons)
    }

    mutating func constrain() {
        var buttonIDs = Set<UUID>()
        buttons = Array(buttons.filter { buttonIDs.insert($0.id).inserted }.prefix(32))
        for index in buttons.indices { buttons[index].constrain() }
        mouseSensitivity = mouseSensitivity.isFinite ? min(3, max(0.25, mouseSensitivity)) : 1
        if !["trackpad", "direct"].contains(mouseMode) { mouseMode = "trackpad" }
        joystick?.constrain()
        var stickIDs = Set<UUID>()
        if let first = joystick { stickIDs.insert(first.id) }
        additionalJoysticks = additionalJoysticks.map { values in
            Array(values.filter { stickIDs.insert($0.id).inserted }.prefix(3)).map { value in
                var stick = value
                stick.constrain()
                return stick
            }
        }
        if sticks.contains(where: { $0.mode == "floating" }) { mouseEnabled = false }
        controller?.constrain()
        gestures?.constrain()
        if let opacity = opacity { self.opacity = opacity.isFinite ? min(1, max(0.2, opacity)) : 0.7 }
        if let hapticStyle, !["off", "light", "medium", "rigid"].contains(hapticStyle) { self.hapticStyle = nil }
    }
}

struct TouchGestures: Codable, Equatable {
    var enabled=false
    var twoFingerTap="Mouse Right"
    var threeFingerTap="Escape"
    var scroll=true
    var scrollSpeed: Double?
    var reverseScroll: Bool?
    var edgeScroll: String?
    var edgeScrollWidth: Double?
    var cameraLook: String?
    var cameraButton: String?
    var cameraVerticalGain: Double?
    var cameraInvertY: Bool?
    var cameraMouseButton: Int? { cameraButton == "none" ? nil : (cameraButton == "left" ? 1 : 2) }
    var cameraVerticalMultiplier: Double { (cameraVerticalGain ?? 1) * (cameraInvertY == true ? -1 : 1) }
    var scrollPointsPerStep: Double { 24 / min(4, max(0.25, scrollSpeed ?? 1)) }
    var twoFingerDrag: Bool?
    var twoFingerDragButton: String?
    var twoFingerDoubleTap: String?
    var secondFingerClick: String?
    var secondFingerButton: Int? { secondFingerClick == "left" ? 1 : (secondFingerClick == "right" ? 2 : nil) }
    var dragMouseButton: Int { twoFingerDragButton == "right" ? 2 : 1 }
    mutating func constrain() {
        if let speed = scrollSpeed { scrollSpeed = speed.isFinite ? min(4, max(0.25, speed)) : 1 }
        if let width = edgeScrollWidth { edgeScrollWidth = width.isFinite ? min(80, max(20, width)) : 36 }
        if let edge = edgeScroll, !["left", "right"].contains(edge) { edgeScroll = nil }
        if let area = cameraLook, !["right", "full"].contains(area) { cameraLook = nil }
        if let button = cameraButton, !["none", "left", "right"].contains(button) { cameraButton = nil }
        if let gain = cameraVerticalGain { cameraVerticalGain = gain.isFinite ? min(2.5, max(0.25, gain)) : 1 }
        if let key = twoFingerDoubleTap { twoFingerDoubleTap = String(key.prefix(32)) }
        twoFingerTap=String(twoFingerTap.prefix(32)); threeFingerTap=String(threeFingerTap.prefix(32))
        if let click = secondFingerClick, !["left", "right"].contains(click) { secondFingerClick = nil }
        if let button = twoFingerDragButton, !["left", "right"].contains(button) { twoFingerDragButton = nil }
    }
}

struct MouseWheelMotion {
    private var remainder: Double = 0
    mutating func reset() { remainder = 0 }
    mutating func steps(delta: Double, profile: TouchGestures) -> Int {
        guard delta.isFinite else { return 0 }
        remainder += delta * (profile.reverseScroll == true ? -1 : 1)
        let count = max(-24, min(24, remainder / profile.scrollPointsPerStep))
        let steps = Int(count.rounded(.towardZero))
        remainder -= Double(steps) * profile.scrollPointsPerStep
        // Do not keep a backlog of thousands of wheel events after a large jump.
        if abs(count) == 24 { remainder = 0 }
        return steps
    }
}

enum ControlKeys {
    static func sanitized(_ input: String?) -> String? {
        guard let input else { return nil }
        let key = String(input.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        return key.isEmpty || key == "None" || HoldSpeedInput(rawValue: key) != nil ? nil : key
    }
    static let all: [String] = {
        var keys = ["Up", "Down", "Left", "Right", "Enter", "Escape", "Space", "Tab", "Shift", "Control", "Alt", "Meta", "Backspace", "Delete", "Insert", "Home", "End", "PageUp", "PageDown"]
        keys += (65...90).map { String(UnicodeScalar($0)!) }
        keys += (0...9).map { String($0) }
        keys += (1...12).map { "F\($0)" }
        keys += ["-", "=", "[", "]", ";", "'", ",", ".", "/", "\\", "`", "Mouse Left", "Mouse Right", "Mouse Middle"]
        keys += ["Pad A", "Pad B", "Pad X", "Pad Y", "Pad L1", "Pad R1", "Pad Select", "Pad Start", "Pad L3", "Pad R3", "Pad Up", "Pad Down", "Pad Left", "Pad Right", "Pad L2", "Pad R2"]
        return keys
    }()
}
