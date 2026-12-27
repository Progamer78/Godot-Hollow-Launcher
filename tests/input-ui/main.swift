import UIKit
import SwiftUI
import ObjectiveC

// Engine endpoints are recorded here; the UIKit views and GameInput are the
// actual app sources, not copies. This checks view lifetime and keyboard input,
// not Godot rendering or the native engine bridges.
enum PlayerRuntime {
    static var keyEvents: [(String, Bool)] = []
    static var cursorPolls = 0
    static var cursorPositionReads = 0
    static var cursorVisibilityReads = 0
    static var mouseEvents: [(Int, Bool)] = []
    static var scrollEvents: [Int] = []
    static var motionEvents: [CGPoint] = []
    static func setKey(_ key: String, pressed: Bool) { keyEvents.append((key, pressed)) }
    static func releaseKeys() {}
    static func setMouseButton(_ button: Int, pressed: Bool) { mouseEvents.append((button, pressed)) }
    static func scrollMouse(_ direction: Int) { scrollEvents.append(direction) }
    static func mouseCaptured() -> Bool { false }
    static func mouseCursorRevision() -> UInt { cursorPolls += 1; return 1 }
    static func mouseCursorImage() -> UIImage? { nil }
    static func mouseCursorHotspot() -> CGPoint { .zero }
    static func mousePosition(in view: UIView) -> CGPoint { cursorPositionReads += 1; return CGPoint(x: 20, y: 20) }
    static func mouseCursorVisible() -> Bool { cursorVisibilityReads += 1; return true }
    static func moveMouse(_ point: CGPoint, from view: UIView, relative: Bool) { if relative { motionEvents.append(point) } }
}
struct SmokeReply { let ok: Bool; let speed: Double }

// Feed touch positions through the real UIView event handlers. This does not
// inject system gestures; it exercises the multi-finger state and releases.
final class SmokeTouch: UITouch {
    var point = CGPoint.zero
    var state = UITouch.Phase.began
    override func location(in view: UIView?) -> CGPoint { point }
    override var phase: UITouch.Phase { state }
    override var timestamp: TimeInterval { 1 }
}
enum ToolsBridge {
    static var textChunks: [String] = []
    static var commands: [[String: Any]] = []
    static var speed = 1.0
    static func send(_ command: [String: Any]) -> SmokeReply {
        commands.append(command)
        if let text = command["text"] as? String { textChunks.append(text) }
        if command["action"] as? String == "options", let value = command["speed"] as? Double { speed = value }
        return SmokeReply(ok: true, speed: speed)
    }
}

@main
final class InputSmokeApp: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private var checkLog: [String] = []
    private func record(_ message: String) { checkLog.append(message); print(message); fflush(stdout) }
    private func finish(_ success: Bool, _ message: String) {
        record("PLAYER_INPUT_UI_\(success ? "PASS" : "FAIL"): \(message)")
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try checkLog.joined(separator: "\n").write(to: folder.appendingPathComponent("input-ui-result.log"), atomically: true, encoding: .utf8)
        } catch { print("Could not record input test result: \(error)") }
        fflush(stdout); exit(success ? 0 : 1)
    }
    private func check(_ value: @autoclosure () -> Bool, _ message: String) {
        if !value() { finish(false, message) }
    }
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let controller = UIViewController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = controller; self.window = window; window.makeKeyAndVisible()
        DispatchQueue.main.async { self.exerciseLibraryLinks(in: controller) }
        return true
    }

    private func exerciseLibraryLinks(in parent: UIViewController) {
        var made = 0
        func detail() -> some View {
            made += 1
            return Form {
                ForEach(0..<20) { section in
                    Section(header: Text("Game settings \(section)")) {
                        Toggle("Show controls", isOn: .constant(true))
                        Text("Detected Godot engine and import details")
                    }
                }
            }
        }
        let destination = HollowDestination { detail() }
        check(made == 0, "The library must not build the game details form when creating a row")
        _ = destination.body
        check(made == 1, "Opening the destination builds the details form")

        let host = UIHostingController(rootView: NavigationView {
            List {
                ForEach(0..<30) { index in
                    NavigationLink(destination: HollowDestination { detail() }) {
                        Label("Game \(index + 1)", systemImage: "gamecontroller")
                    }
                }
                NavigationLink("Library storage", destination: HollowDestination { Text("Storage") })
                NavigationLink("Library backup", destination: HollowDestination { Text("Backup") })
            }.navigationTitle("Library")
        }.navigationViewStyle(StackNavigationViewStyle()))
        parent.addChild(host)
        host.view.frame = parent.view.bounds
        parent.view.addSubview(host.view)
        host.didMove(toParent: parent)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            host.view.layoutIfNeeded()
            self.check(host.view.window != nil, "The library with game and maintenance links rendered")
            self.record("PLAYER_INPUT_UI_CHECK: lazy library navigation layout PASS")
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
            self.exercise(parent.view)
        }
    }

    private func exercise(_ root: UIView) {
        let unsafe = unsafeLifetimeSelectors(KeyButton.self)
        check(unsafe.isEmpty, "Control overrides object-lifetime selectors \(unsafe)")
        for index in 0..<100 {
            autoreleasepool {
                let button = KeyButton(type: .custom)
                button.mappedKey = "Space"; button.behavior = "toggle"
                button.setTitle("Input \(index)", for: .normal)
                root.addSubview(button)
                button.isHighlighted = true; button.isSelected = true
                button.resetHeldInputs()
                NotificationCenter.default.post(name: Notification.Name("GodotPlayerReleaseInputs"), object: nil)
                button.removeFromSuperview()
            }
        }
        record("PLAYER_INPUT_UI_CHECK: control lifetime PASS")
        let joystick = JoystickTouchView(frame: CGRect(x: 0, y: 0, width: 128, height: 128))
        joystick.configuration.output = "gamepad"
        root.addSubview(joystick)
        for _ in 0..<10 { joystick.setNeedsLayout(); joystick.layoutIfNeeded() }
        check(!ToolsBridge.commands.contains { ($0["kind"] as? String) == "axis" }, "Idle joystick layout must not inject controller events")
        let keyboard = GameKeyboardTextView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), textContainer: nil)
        root.addSubview(keyboard)
        keyboard.text = "Aé🙂"; keyboard.textViewDidChange(keyboard)
        check(ToolsBridge.textChunks.joined() == "Aé🙂" && keyboard.text.isEmpty, "Committed Unicode must go directly to the game once")
        keyboard.deleteBackward()
        check(PlayerRuntime.keyEvents.count == 2 && PlayerRuntime.keyEvents[0].0 == "Backspace" && PlayerRuntime.keyEvents[0].1 && !PlayerRuntime.keyEvents[1].1, "Empty responder must forward Backspace press/release")
        ToolsBridge.textChunks = []
        let pasted = String(repeating: "é🙂", count: 1600)
        check(GameInput.text(pasted), "Long Unicode paste accepted")
        check(ToolsBridge.textChunks.joined() == pasted && ToolsBridge.textChunks.allSatisfy { $0.unicodeScalars.count <= 512 }, "Paste must preserve characters across bounded native requests")
        GameInput.key("Space", pressed: true); GameInput.axis(0, value: 0.7); GameInput.release()
        check(GameInput.debugKeys.isEmpty && GameInput.axes.isEmpty, "Focus cancellation clears input state")
        GameInput.axis(0,value:0.4,source:"left"); GameInput.axis(0,value:0.2,source:"right")
        check(abs((GameInput.axes[0] ?? 0)-0.6)<0.001,"Concurrent input sources combine axis state")
        GameInput.axis(0,value:0,source:"left")
        check(GameInput.axes[0] == 0.2,"Releasing one stick does not cancel another")
        GameInput.release()
        GameInput.outputDevice=0
        GameInput.key("Pad A",pressed:true); GameInput.release()
        check(ToolsBridge.commands.contains { ($0["device"] as? Int) == 0 && ($0["kind"] as? String) == "button" && ($0["pressed"] as? Bool) == false },"Controller profile release reaches player-one output")
        GameInput.outputDevice=nil
        record("PLAYER_INPUT_UI_CHECK: joystick, keyboard, Unicode and release PASS")
        let mouse = MouseTouchView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        root.addSubview(mouse)
        var dragProfile = TouchGestures(); dragProfile.enabled = true; dragProfile.twoFingerDrag = true
        for button in ["left", "right"] {
            dragProfile.twoFingerDragButton = button
            let number = button == "right" ? 2 : 1
            for end in ["primary", "secondary", "cancel", "profile"] {
                mouse.configureGestures(dragProfile)
                PlayerRuntime.mouseEvents = []
                let primary = SmokeTouch(), secondary = SmokeTouch()
                secondary.point = CGPoint(x: 40, y: 40)
                mouse.touchesBegan([primary], with: nil)
                mouse.touchesBegan([secondary], with: nil)
                secondary.state = .moved; secondary.point.y += 20
                mouse.touchesMoved([secondary], with: nil)
                if end == "primary" { primary.state = .ended; mouse.touchesEnded([primary], with: nil) }
                else if end == "secondary" { secondary.state = .ended; mouse.touchesEnded([secondary], with: nil) }
                else if end == "cancel" { primary.state = .cancelled; mouse.touchesCancelled([primary], with: nil) }
                else { var changed = dragProfile; changed.twoFingerDragButton = button == "left" ? "right" : "left"; mouse.configureGestures(changed) }
                mouse.cancelTouch()
                check(PlayerRuntime.mouseEvents.count == 2 && PlayerRuntime.mouseEvents[0].0 == number && PlayerRuntime.mouseEvents[0].1 && PlayerRuntime.mouseEvents[1].0 == number && !PlayerRuntime.mouseEvents[1].1,
                      "\(button) drag must press/release its own button on \(end)")
            }
        }
        var camera = TouchGestures(); camera.cameraLook = "right"; camera.cameraButton = "right"
        mouse.configureGestures(camera)
        PlayerRuntime.mouseEvents = []; PlayerRuntime.motionEvents = []
        let looking = SmokeTouch(); looking.point = CGPoint(x: 60, y: 20)
        mouse.touchesBegan([looking], with: nil)
        looking.state = .moved; looking.point.y += 15; mouse.touchesMoved([looking], with: nil)
        looking.state = .ended; mouse.touchesEnded([looking], with: nil)
        check(PlayerRuntime.mouseEvents.count == 2 && PlayerRuntime.mouseEvents[0].0 == 2 && PlayerRuntime.mouseEvents[0].1 && !PlayerRuntime.mouseEvents[1].1 && PlayerRuntime.motionEvents.last?.y == 15, "One-finger camera sends relative movement while holding and releasing right click")
        camera.cameraInvertY = true; camera.cameraVerticalGain = 2
        mouse.configureGestures(camera)
        let inverted = SmokeTouch(); inverted.point = CGPoint(x: 65, y: 20)
        mouse.touchesBegan([inverted], with: nil)
        inverted.state = .moved; inverted.point.x += 8; inverted.point.y += 12; mouse.touchesMoved([inverted], with: nil)
        inverted.state = .ended; mouse.touchesEnded([inverted], with: nil)
        check(PlayerRuntime.motionEvents.last == CGPoint(x: 8, y: -24), "Camera inversion and vertical gain leave horizontal movement alone")
        camera.cameraButton = "none"; camera.edgeScroll = "right"; camera.edgeScrollWidth = 20; camera.scrollSpeed = 2
        mouse.configureGestures(camera)
        PlayerRuntime.mouseEvents = []; PlayerRuntime.scrollEvents = []; PlayerRuntime.motionEvents = []
        let scrolling = SmokeTouch(); scrolling.point = CGPoint(x: 95, y: 10)
        mouse.touchesBegan([scrolling], with: nil)
        scrolling.state = .moved; scrolling.point.y += 12; mouse.touchesMoved([scrolling], with: nil)
        scrolling.state = .ended; mouse.touchesEnded([scrolling], with: nil)
        check(PlayerRuntime.scrollEvents == [1] && PlayerRuntime.mouseEvents.isEmpty && PlayerRuntime.motionEvents.isEmpty, "Edge scrolling sends wheel input without clicking or moving the pointer, even with camera look enabled")
        let tap = SmokeTouch(); tap.point = CGPoint(x: 65, y: 20)
        mouse.touchesBegan([tap], with: nil); tap.state = .ended; mouse.touchesEnded([tap], with: nil)
        check(PlayerRuntime.mouseEvents.isEmpty, "No-button camera look does not generate a tap click")
        mouse.configureGestures(TouchGestures())
        record("PLAYER_INPUT_UI_CHECK: one-finger camera and independent edge scrolling PASS")
        var trackpad = TouchGestures(); trackpad.enabled = true
        mouse.configureGestures(trackpad)
        check(mouse.gestureRecognizers?.allSatisfy { !$0.delaysTouchesEnded } == true,
              "A multi-touch recognizer must not hold up the Trackpad touch end")
        func trackpadTap(_ positions: [CGPoint]) {
            let finger = SmokeTouch()
            finger.point = positions[0]
            mouse.touchesBegan([finger], with: nil)
            for point in positions.dropFirst().dropLast() {
                finger.state = .moved; finger.point = point
                mouse.touchesMoved([finger], with: nil)
            }
            finger.state = .ended; finger.point = positions.last!
            mouse.touchesEnded([finger], with: nil)
        }
        let origin = CGPoint(x: 28, y: 28)
        let jitter = CGPoint(x: 36, y: 28)
        PlayerRuntime.mouseEvents = []
        func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 1.0) {
            let deadline = Date().addingTimeInterval(timeout)
            while !condition() && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
        }
        trackpadTap([origin, jitter, origin, jitter, origin])
        check(PlayerRuntime.mouseEvents.count == 1 && PlayerRuntime.mouseEvents[0].1,
              "A short Trackpad tap with back-and-forth jitter presses immediately on lift")
        waitUntil { PlayerRuntime.mouseEvents.count >= 2 }
        check(PlayerRuntime.mouseEvents.count == 2 && !PlayerRuntime.mouseEvents[1].1,
              "The Trackpad click releases after its timed press")
        PlayerRuntime.mouseEvents = []
        trackpadTap([origin, CGPoint(x: 50, y: 28), origin, origin])
        trackpadTap([origin, CGPoint(x: 48, y: 28)])
        check(PlayerRuntime.mouseEvents.isEmpty, "Trackpad swipes, including movement at lift and return trips, do not click")
        trackpadTap([origin, origin]); trackpadTap([origin, origin])
        check(PlayerRuntime.mouseEvents.map { $0.1 } == [true], "Overlapping Trackpad taps queue separate click edges")
        waitUntil { PlayerRuntime.mouseEvents.count >= 4 }
        check(PlayerRuntime.mouseEvents.map { $0.1 } == [true, false, true, false], "Two Trackpad taps yield two distinct presses")
        PlayerRuntime.mouseEvents = []
        trackpadTap([origin, origin]); trackpadTap([origin, origin])
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.16))
        check(PlayerRuntime.mouseEvents.map { $0.1 } == [true, false] && GameInput.mouseButtons.isEmpty,
              "A focus loss releases the current click and drops queued clicks")
        PlayerRuntime.mouseEvents = []
        mouse.mode = "direct"
        mouse.configureGestures(TouchGestures())
        let direct = SmokeTouch(); direct.point = origin
        mouse.touchesBegan([direct], with: nil)
        check(PlayerRuntime.mouseEvents.map { $0.1 } == [true], "Direct Touch still presses as soon as a finger lands")
        direct.state = .ended; mouse.touchesEnded([direct], with: nil)
        check(PlayerRuntime.mouseEvents.map { $0.1 } == [true, false], "Direct Touch still releases on lift")
        mouse.mode = "trackpad"
        mouse.configureGestures(TouchGestures())
        record("PLAYER_INPUT_UI_CHECK: Trackpad tap timing, cancellation and Direct Touch PASS")
        ToolsBridge.speed = 1.5
        let fast = HoldSpeedInput.fast.rawValue, slow = HoldSpeedInput.slow.rawValue
        GameInput.key(fast, pressed: true); GameInput.key(fast, pressed: true)
        check(ToolsBridge.speed == 3, "Held fast forward doubles playback within the speed limit")
        GameInput.key(fast, pressed: false)
        check(ToolsBridge.speed == 3, "Another input still holding the speed modifier keeps it active")
        GameInput.key(slow, pressed: true)
        check(ToolsBridge.speed == 0.75, "Slow motion takes precedence over fast forward")
        GameInput.key(slow, pressed: false)
        check(ToolsBridge.speed == 3, "Speed returns to fast forward if it is still held")
        GameInput.release()
        check(ToolsBridge.speed == 1.5 && !GameInput.debugKeys.contains(fast), "Releasing all inputs restores the previous speed")
        GameInput.key(slow, pressed: true)
        ToolsBridge.speed = 1
        GameInput.key(slow, pressed: false)
        check(ToolsBridge.speed == 1, "Releasing a speed modifier preserves a newer change from the game")
        record("PLAYER_INPUT_UI_CHECK: held playback speed and restoration PASS")
        record("PLAYER_INPUT_UI_CHECK: left/right two-finger drag and cancellation PASS")
        // Exercise the same updater used by the display-link callback directly.
        // Headless CI does not guarantee a rendered frame within a wall-clock
        // interval; lack of that frame is not evidence of a cursor crash.
        let before = PlayerRuntime.cursorPolls
        let positionsBefore = PlayerRuntime.cursorPositionReads
        let visibilityBefore = PlayerRuntime.cursorVisibilityReads
        mouse.updateCursor()
        var gestures = TouchGestures(); gestures.enabled = true; gestures.secondFingerClick = "right"
        mouse.configureGestures(gestures)
        check(mouse.gestureRecognizers?.allSatisfy { !$0.isEnabled } == true, "Second-finger click must disable conflicting recognizers without intercepting the pointer")
        gestures.secondFingerClick = nil
        mouse.configureGestures(gestures)
        check(mouse.gestureRecognizers?.contains { $0.isEnabled } == true, "Ordinary trackpad gestures resume when second-finger click is off")
        check(PlayerRuntime.cursorPolls == before + 1 && PlayerRuntime.cursorPositionReads == positionsBefore + 1 && PlayerRuntime.cursorVisibilityReads == visibilityBefore + 1, "Cursor updater reads revision, position and visibility")
        check(mouse.subviews.first?.frame.origin == CGPoint(x: 20, y: 20) && mouse.subviews.first?.isHidden == false, "Cursor updater applies the game position and visibility to the view")
        record("PLAYER_INPUT_UI_CHECK: cursor state and view update PASS")
        DispatchQueue.main.async {
            mouse.stop(); mouse.removeFromSuperview()
            joystick.removeFromSuperview()
            keyboard.dismissKeyboard(notify: false); keyboard.removeFromSuperview()
            self.exercisePinnedMonitor(root)
        }
    }

    private func exercisePinnedMonitor(_ root: UIView) {
        // Compare actual rendered pixels with an identical very long name but
        // different values. In the old combined/truncated Text both images
        // were identical: the value was entirely offscreen behind the name.
        let name = String(repeating: "/root/GlobalState.characters.relationships.long_variable_name", count: 20)
        let pinID = UUID()
        let host = UIHostingController(rootView: HollowPinnedHUD(rows: [PinnedReadout(id: pinID, name: name, value: "12345")]))
        window?.rootViewController?.addChild(host)
        host.view.frame = CGRect(x: 0, y: 140, width: 240, height: 110)
        host.view.backgroundColor = .black
        root.addSubview(host.view); host.didMove(toParent: window?.rootViewController)
        host.view.setNeedsLayout(); host.view.layoutIfNeeded()
        func rendered() -> UIImage {
            host.view.layoutIfNeeded()
            let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true; format.preferredRange = .standard
            return UIGraphicsImageRenderer(size: host.view.bounds.size, format: format).image { _ in
                self.check(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true), "Pin monitor renders into the test image")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            let firstImage = rendered()
            host.rootView = HollowPinnedHUD(rows: [PinnedReadout(id: pinID, name: name, value: "98765")])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                let secondImage = rendered()
                let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                try? firstImage.pngData()?.write(to: folder.appendingPathComponent("hud-long-name-first.png"))
                try? secondImage.pngData()?.write(to: folder.appendingPathComponent("hud-long-name-second.png"))
                guard let first = firstImage.cgImage?.dataProvider?.data, let second = secondImage.cgImage?.dataProvider?.data else {
                    self.finish(false, "Pin monitor pixel data unavailable"); return
                }
                let a = first as Data, b = second as Data
                self.check(a.count == b.count, "Pin monitor rendering has consistent pixel dimensions")
                let changed = zip(a, b).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
                self.check(changed > 100, "Long pin name must leave the changing value visible (changed bytes: \(changed))")
                self.record("PLAYER_INPUT_UI_CHECK: long-name pin monitor values visible PASS (\(changed) changed pixel bytes)")
                host.willMove(toParent: nil); host.view.removeFromSuperview(); host.removeFromParent()
                self.finish(true, "control construction/lifetime, cursor, keyboard, Unicode, release and long-name pinned HUD values")
            }
        }
    }
}
