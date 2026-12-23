import SwiftUI
import Combine
import GameController
import UIKit
import CoreHaptics

enum ControllerSnapshot {
    static func buttons(_ controller: GCController) -> [(String, GCControllerButtonInput)] {
        var result: [(String, GCControllerButtonInput)] = []
        if let g = controller.extendedGamepad {
            result = [("A",g.buttonA),("B",g.buttonB),("X",g.buttonX),("Y",g.buttonY),("L1",g.leftShoulder),("R1",g.rightShoulder),("L2",g.leftTrigger),("R2",g.rightTrigger),("Menu",g.buttonMenu),("Up",g.dpad.up),("Down",g.dpad.down),("Left",g.dpad.left),("Right",g.dpad.right)]
            if let b=g.buttonOptions { result.append(("Options",b)) }
            if let b=g.buttonHome { result.append(("Home",b)) }
            if let b=g.leftThumbstickButton { result.append(("L3",b)) }
            if let b=g.rightThumbstickButton { result.append(("R3",b)) }
        }
        var seen=Set(result.map { ObjectIdentifier($0.1) })
        for (name,button) in controller.physicalInputProfile.buttons.sorted(by: { $0.key < $1.key }) where seen.insert(ObjectIdentifier(button)).inserted {
            result.append(("Extra: " + name,button))
        }
        return result
    }
}

final class ControllerInput: ObservableObject {
    let shortcuts = PassthroughSubject<ControllerShortcut, Never>()
    let activity = PassthroughSubject<Void, Never>()
    var readRumble: (() -> ToolReply)?
    private var timer: Timer?
    private var profile=ControllerProfile()
    private var held=Set<String>()
    private var lastAxes: [Int:Double]=[:]
    private weak var view: UIView?
    private var last=Date()
    private var device: ObjectIdentifier?
    private var gameplayEnabled = false
    private var shortcutEdges = ControllerShortcutEdges()
    private var wheel = ControllerWheelMotion()
    private var wasUsingController = false
    private var rumbleEngine: CHHapticEngine?
    private var rumblePlayer: CHHapticPatternPlayer?
    private var rumbleStamp: String?
    private var rumblePoll = Date.distantPast

    func configure(_ value: ControllerProfile?, active: Bool, gameplayEnabled: Bool, view: UIView) {
        var p=value ?? ControllerProfile(); p.constrain()
        if profile != p { releaseGameplay(); shortcutEdges.reset(); profile=p }
        self.view=view
        guard (p.enabled || p.hideTouchOnInput == true) && active else { stop(); return }
        if !gameplayEnabled && self.gameplayEnabled { releaseGameplay() }
        self.gameplayEnabled = gameplayEnabled
        if timer == nil {
            last=Date()
            let timer=Timer(timeInterval: 1.0/60, repeats: true) { [weak self] _ in self?.poll() }
            self.timer=timer; RunLoop.main.add(timer, forMode: .common)
        }
    }
    func stop() {
        timer?.invalidate(); timer=nil; releaseGameplay(); shortcutEdges.reset(); device=nil; wasUsingController = false
        rumbleEngine?.stop(completionHandler: nil); rumbleEngine = nil
    }
    deinit { timer?.invalidate() }
    func releaseGameplay() {
        for key in GameInput.ordered(held).reversed() { GameInput.key(key, pressed: false) }; held=[]
        for axis in lastAxes.keys { GameInput.axis(axis,value:0,source:"physical-controller") }; lastAxes=[:]
        wheel.reset()
        try? rumblePlayer?.stop(atTime: CHHapticTimeImmediate)
        rumblePlayer = nil
    }
    private func poll() {
        let now=Date(), dt=min(0.05,max(0,now.timeIntervalSince(last))); last=now
        guard let controller=GCController.controllers().first else { releaseGameplay(); shortcutEdges.reset(); device=nil; wasUsingController = false; return }
        let id=ObjectIdentifier(controller)
        if device != id {
            releaseGameplay(); shortcutEdges.reset(); device=id
            rumbleEngine?.stop(completionHandler: nil); rumbleEngine = nil
        }
        let buttons = ControllerSnapshot.buttons(controller)
        if profile.hideTouchOnInput == true {
            let pad = controller.extendedGamepad
            let stickMoved = [pad?.leftThumbstick, pad?.rightThumbstick].contains { stick in
                guard let stick else { return false }
                return hypot(Double(stick.xAxis.value), Double(stick.yAxis.value)) > max(0.3, profile.deadzone)
            }
            let used = buttons.contains(where: { $0.1.isPressed }) || stickMoved
            if used && !wasUsingController && gameplayEnabled { activity.send() }
            wasUsingController = used
        }
        guard profile.enabled else { return }
        var next=Set<String>(), axes: [Int:Double]=[:]
        var pressedShortcuts = Set<ControllerShortcut>()
        for (name,button) in buttons {
            let target=profile.target(name)
            if let shortcut = ControllerShortcut(rawValue: target) {
                if button.isPressed { pressedShortcuts.insert(shortcut) }
                continue
            }
            guard gameplayEnabled else { continue }
            if target == "Pad L2" || target == "Pad R2" {
                let axis=target == "Pad L2" ? 4 : 5
                axes[axis]=max(axes[axis] ?? 0,Double(button.value))
            } else if button.isPressed, target != "None", !target.isEmpty { next.insert(target) }
        }
        let triggered = shortcutEdges.presses(pressedShortcuts)
        defer {
            for shortcut in ControllerShortcut.allCases where triggered.contains(shortcut) { shortcuts.send(shortcut) }
        }
        guard gameplayEnabled else { return }
        if profile.forwardRumble == true && now.timeIntervalSince(rumblePoll) >= 0.05 {
            rumblePoll = now
            updateRumble(controller)
        }
        var wheelTilt = 0.0
        if let g=controller.extendedGamepad {
            for (name,mode,stick,base) in [("Left Stick",profile.leftMode,g.leftThumbstick,0),("Right Stick",profile.rightMode,g.rightThumbstick,2)] {
                let curve = base == 0 ? profile.leftCurve : profile.rightCurve
                let (x,y)=profile.stick(Double(stick.xAxis.value),-Double(stick.yAxis.value),curve:curve)
                if mode == "gamepad" { axes[base]=x; axes[base+1]=y }
                if mode == "keys" {
                    for (direction,pressed) in [("Up",y < -0.35),("Down",y > 0.35),("Left",x < -0.35),("Right",x > 0.35)] where pressed {
                        let target=profile.target(name+" "+direction); if target != "None" { next.insert(target) }
                    }
                }
                if mode == "mouse", let view=view, x != 0 || y != 0 {
                    GameInput.moveMouse(CGPoint(x:CGFloat(x*profile.mouseSpeed*dt),y:CGFloat(y*profile.mouseSpeed*dt)),from:view,relative:true)
                }
                if mode == "wheel" {
                    let (_, tilt) = profile.stick(0, -Double(stick.yAxis.value), curve: curve)
                    if abs(tilt) > abs(wheelTilt) { wheelTilt = tilt }
                }
            }
        }
        for key in GameInput.ordered(held.subtracting(next)).reversed() { GameInput.key(key,pressed:false) }
        for key in GameInput.ordered(next.subtracting(held)) { GameInput.key(key,pressed:true) }; held=next
        for axis in Set(lastAxes.keys).union(axes.keys) where lastAxes[axis] != axes[axis] { GameInput.axis(axis,value:axes[axis] ?? 0,source:"physical-controller") }
        lastAxes=axes
        let steps = wheel.steps(tilt: wheelTilt, elapsed: dt, rate: profile.wheelRate ?? 12, reverse: profile.reverseWheel == true)
        for _ in 0..<abs(steps) { GameInput.scroll(steps > 0 ? 1 : -1) }
    }

    private func updateRumble(_ controller: GCController) {
        guard let haptics = controller.haptics, haptics.supportedLocalities.contains(.default),
              let sample = readRumble?(), let stamp = sample.rumbleStamp, stamp != rumbleStamp else { return }
        rumbleStamp = stamp
        try? rumblePlayer?.stop(atTime: CHHapticTimeImmediate)
        rumblePlayer = nil
        guard let strength = sample.rumbleStrength, strength.isFinite, strength > 0, let seconds = sample.rumbleSeconds, seconds.isFinite else { return }
        let engine = rumbleEngine ?? haptics.createEngine(withLocality: .default)
        guard let engine else { return }
        rumbleEngine = engine
        do {
            try engine.start()
            let level = CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(min(1, strength)))
            let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [level], relativeTime: 0,
                                      duration: seconds > 0 ? min(15, max(0.03, seconds)) : 2)
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
            rumblePlayer = player
        } catch { rumbleEngine = nil }
    }
}

struct ControllerEditor: View {
    @State var profile: ControllerProfile
    let onSave: (ControllerProfile) -> Void
    @Environment(\.presentationMode) private var presentation
    @State private var available: [String]=[]
    @State private var status="Connect a controller in iOS Settings."
    @State private var sticks = ""
    private let timer=Timer.publish(every:0.2,on:.main,in:.common).autoconnect()
    var body: some View {
        NavigationView {
            Form {
                Toggle("Use this controller profile",isOn:$profile.enabled)
                Text(status).font(.caption)
                if !sticks.isEmpty { Text(sticks).font(.system(.caption, design: .monospaced)) }
                Text("When enabled, this profile replaces native controller forwarding. Extra buttons appear only when iOS exposes them independently. Some 8BitDo paddles duplicate standard buttons in firmware.").font(.caption)
                Section(header:Text("Sticks")) {
                    modePicker("Left stick",mode:$profile.leftMode)
                    modePicker("Right stick",mode:$profile.rightMode)
                    curvePicker("Left stick response", value: $profile.leftCurve)
                    curvePicker("Right stick response", value: $profile.rightCurve)
                    Toggle("Hide touch controls on controller input", isOn: Binding(get: { profile.hideTouchOnInput == true }, set: { profile.hideTouchOnInput = $0 }))
                    if profile.enabled {
                        Toggle("Forward remapped controller rumble", isOn: Binding(get: { profile.forwardRumble == true }, set: { profile.forwardRumble = $0 }))
                    }
                    Text("Deadzone \(Int(profile.deadzone*100))%")
                    Slider(value:$profile.deadzone,in:0.05...0.6)
                    Text("Mouse speed \(Int(profile.mouseSpeed))")
                    Slider(value:$profile.mouseSpeed,in:100...2000)
                    if profile.usesWheel {
                        let rate = Binding(get: { profile.wheelRate ?? 12 }, set: { profile.wheelRate = $0 })
                        Text("Mouse wheel speed \(Int(rate.wrappedValue)) steps/sec")
                        Slider(value: rate, in: 2...30, step: 1)
                        Toggle("Reverse mouse wheel", isOn: Binding(get: { profile.reverseWheel ?? false }, set: { profile.reverseWheel = $0 }))
                    }
                }
                Section(header:Text("Buttons and direction keys")) {
                    Text("Hollow shortcuts control the launcher while you play. Assign ‘Hollow Menu’ to open and close the in-game menu with a button.").font(.caption)
                    ForEach(Array(Set(ControllerProfile.defaults.keys).union(available).union(profile.bindings.keys)).sorted(),id:\.self) { name in
                        bindingRow(name)
                    }
                }
                Text("Examples: Space, Enter, Escape, Shift, W, Pad A, Pad R2, Mouse Left. Assign a stick to Mouse and a button to Mouse Left for pointer control.").font(.caption)
            }.navigationTitle("Controller")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Cancel") { presentation.wrappedValue.dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button("Save") { profile.constrain(); onSave(profile); presentation.wrappedValue.dismiss() } }
            }
        }.navigationViewStyle(StackNavigationViewStyle())
        .onReceive(timer) { _ in
            guard let c=GCController.controllers().first else { status="No controller connected."; available=[]; sticks=""; return }
            let buttons=ControllerSnapshot.buttons(c)
            available=buttons.map { $0.0 }
            let pressed=buttons.filter { $0.1.isPressed }.map { $0.0 }.joined(separator:", ")
            status=(c.vendorName ?? "Controller") + (pressed.isEmpty ? " · Press a button to identify it." : " · "+pressed)
            if let gamepad = c.extendedGamepad {
                sticks = String(format: "Left %+.2f, %+.2f    Right %+.2f, %+.2f",
                    gamepad.leftThumbstick.xAxis.value, gamepad.leftThumbstick.yAxis.value,
                    gamepad.rightThumbstick.xAxis.value, gamepad.rightThumbstick.yAxis.value)
            } else { sticks = "" }
        }
    }
    private func curvePicker(_ label: String, value: Binding<String?>) -> some View {
        Picker(label, selection: Binding(get: { value.wrappedValue ?? "linear" }, set: { value.wrappedValue = $0 })) {
            Text("Linear").tag("linear")
            Text("Gentle center").tag("gentle")
            Text("Quick response").tag("aggressive")
        }
    }
    private func modePicker(_ title: String,mode: Binding<String>) -> some View {
        Picker(title, selection: mode) {
            Text("Gamepad").tag("gamepad")
            Text("Keys").tag("keys")
            Text("Mouse").tag("mouse")
            Text("Mouse Wheel").tag("wheel")
            Text("Off").tag("off")
        }
    }
    private func bindingRow(_ name: String) -> some View {
        let selection = Binding<String>(get: { profile.target(name) }, set: { profile.bindings[name] = $0 })
        let standard = ["None"] + ControllerShortcut.allCases.map(\.rawValue) + HoldSpeedInput.allCases.map(\.rawValue) + ControlKeys.all
        let choices = standard.contains(selection.wrappedValue) ? standard : [selection.wrappedValue] + standard
        return VStack(alignment: .leading, spacing: 6) {
            Picker(name, selection: selection) { ForEach(choices, id: \.self) { Text($0).tag($0) } }
            DisclosureGroup("Custom key name") {
                TextField("For example: F13", text: selection).autocapitalization(.none).disableAutocorrection(true)
                    .accessibilityLabel("Custom input for \(name)")
            }.font(.caption)
        }.padding(.vertical, 3)
    }
}
