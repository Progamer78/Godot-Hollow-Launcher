import SwiftUI
import UIKit
import QuartzCore
import AVFoundation

private struct EngineView: UIViewControllerRepresentable {
    let controller: UIViewController
    let ratio: Double
    let orientation: String
    let fit: GameScreenFit
    func makeUIViewController(context: Context) -> PlayerGameContainer {
        PlayerGameContainer(engine: controller, ratio: ratio, orientation: orientation, fit: fit)
    }
    func updateUIViewController(_ controller: PlayerGameContainer, context: Context) {
        controller.updateFit(fit)
    }
}

private final class PlayerGameContainer: UIViewController {
    let engine: UIViewController
    let ratio: Double
    let orientation: String
    private var fit: GameScreenFit
    init(engine: UIViewController, ratio: Double, orientation: String, fit: GameScreenFit) {
        self.engine = engine; self.ratio = ratio; self.orientation = orientation; self.fit = fit
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.clipsToBounds = true
        addChild(engine); view.addSubview(engine.view); engine.didMove(toParent: self)
    }
    func updateFit(_ fit: GameScreenFit) {
        guard self.fit != fit else { return }
        self.fit = fit
        viewIfLoaded?.setNeedsLayout()
    }
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        view.setNeedsLayout()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        var safeArea = view.safeAreaLayoutGuide.layoutFrame
        // SwiftUI extends this host under the display edges. Use the window's
        // hardware insets as well if the host reports a larger safe rectangle.
        if let window = view.window {
            let windowSafe = view.convert(window.safeAreaLayoutGuide.layoutFrame, from: window)
            let intersection = safeArea.intersection(windowSafe)
            if !intersection.isEmpty { safeArea = intersection }
            else if !windowSafe.isEmpty { safeArea = windowSafe }
        }
        let frame = GameViewport.layout(in: view.bounds, safeArea: safeArea, gameAspect: ratio, settings: fit)
        if !frame.isEmpty, engine.view.frame != frame { engine.view.frame = frame }
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        PlayerRuntime.configureGameSystemGestures()
        if #available(iOS 16.0, *) {
            view.window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            let mask: UIInterfaceOrientationMask = orientation == "portrait" ? .portrait : (orientation == "landscape" ? .landscape : [.portrait, .landscape])
            view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
                NSLog("Player orientation request: %@", error.localizedDescription)
            }
        } else { UIViewController.attemptRotationToDeviceOrientation() }
    }
    override var shouldAutorotate: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        orientation == "portrait" ? .portrait : (orientation == "landscape" ? .landscape : [.portrait, .landscape])
    }
    override var prefersStatusBarHidden: Bool { true }
}

struct GameScreen: View {
    let session: GameSession
    @EnvironmentObject private var library: GameLibrary
    @Environment(\.scenePhase) private var phase
    @State private var profile: ControlProfile
    @State private var showButtons: Bool
    @State private var controllerHidden = false
    @State private var layoutName: String?
    @GestureState private var wheel: ControlWheelSelection?
    @State private var editing = false
    @State private var original: ControlProfile?
    @State private var originalVisibility = true
    @State private var selected: ControlButton?
    @State private var editingJoystick = false
    @State private var editingStickID: UUID?
    @State private var showingController = false
    @State private var showingGestures = false
    @State private var showingScreenFit = false
    @State private var screenFit: GameScreenFit
    @StateObject private var toolsState = GameToolsState()
    @StateObject private var controllerInput = ControllerInput()
    @State private var showingTools = false
    @State private var controlArea = CGSize.zero
    @State private var needsInitialLayout: Bool
    @State private var menuOpen = false
    @State private var showingKeyboard = false
    @State private var debuggingInput = false
    @State private var inputStatus = ""
    @State private var gameSpeed = 1.0
    @State private var gameMuted: Bool?
    @State private var gamePaused = false
    @State private var memoryWarningUntil = Date.distantPast
    @State private var pipelineCount: Int?
    @State private var pipelinesUntil = Date.distantPast
    @State private var frameSpikeUntil = Date.distantPast
    @State private var warmingShaders: Bool
    @StateObject private var framePulse = FramePulse()
    @State private var savingBackup = false
    @State private var actionMessage: String?
    @State private var screenshot: URL?
    @State private var sharingScreenshot = false
    @State private var batteryCapApplied: Bool?
    @State private var batteryRestoreScale: Double?
    @State private var batteryRestoreMode: Int?
    @State private var rendererFPS = 0.0
    @State private var rendererSampleCount = 0
    @State private var activeRenderer: String?
    @AppStorage("hollowSpeedPillX") private var speedPillX = 0.55
    @AppStorage("hollowSpeedPillY") private var speedPillY = 0.0
    @GestureState private var speedPillTranslation = CGSize.zero
    @State private var launchReady = false
    @State private var sessionStart = Date()
    @State private var lastTick = Date.distantPast
    @State private var wasActive = true
    private let heartbeat = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()
    @State private var menuHeight: CGFloat = 220
    @AppStorage("playerMenuX") private var menuX = 1.0
    @AppStorage("playerMenuY") private var menuY = 0.0
    @AppStorage("hollowKeepAwake") private var keepAwake = true
    @AppStorage("hollowPerformanceHUD") private var showPerformance = false
    @AppStorage("hollowHUDCorner") private var hudCorner = "topLeft"
    @State private var performance: ToolReply?
    @AppStorage("hollowPinnedMonitor") private var showPins = false
    @State private var pinMonitor = PinnedMonitorState()
    @State private var pinnedReadouts: [PinnedReadout] = []
    @GestureState private var menuTranslation = CGSize.zero

    init(session: GameSession) {
        self.session = session
        _profile = State(initialValue: session.game.controls)
        _showButtons = State(initialValue: session.game.showControls)
        _needsInitialLayout = State(initialValue: session.game.controlProfile == nil)
        _warmingShaders = State(initialValue: session.shaderWarmup)
        _screenFit = State(initialValue: session.game.displayFit)
    }

    private var mouseActive: Bool {
        launchReady && phase == .active && !gamePaused && (profile.mouseEnabled || profile.controller?.mouseEnabled == true) && !editing && !showingKeyboard && !showingTools && !showingController && !showingGestures && !showingScreenFit
    }
    private var currentGame: Game { library.games.first { $0.id == session.id } ?? session.game }
    private var portraitControls: Bool { controlArea.height > controlArea.width }
    private func saveLayout(_ value: ControlProfile, visible: Bool) -> Bool {
        library.saveControls(value, visible: visible, for: session.id, layout: layoutName, portrait: portraitControls)
    }
    private func loadLayout() {
        GameInput.release()
        profile = session.safeLaunch && layoutName == nil ? session.game.controls : currentGame.controls(layout: layoutName, portrait: portraitControls)
        GameInput.outputDevice = profile.controller?.enabled == true ? 0 : nil
        PlayerRuntime.configureController(profile.controller?.enabled == true)
        syncMouseMode()
    }

    private func syncMouseMode() { controllerInput.stop(); PlayerRuntime.setMouseEnabled(mouseActive) }

    private var controllerActive: Bool {
        launchReady && phase == .active && !editing && !showingTools && !showingKeyboard && !showingController && !showingGestures && !showingScreenFit
    }

    private func configureController() {
        controllerInput.configure(profile.controller, active: controllerActive,
                                  gameplayEnabled: !menuOpen && !gamePaused, view: session.controller.view)
    }

    private var gameSurface: some View {
        ZStack {
            EngineView(controller: session.controller, ratio: session.aspectRatio, orientation: session.game.displayOrientation, fit: screenFit)
                .ignoresSafeArea()
                .allowsHitTesting(!editing && !gamePaused && !showingScreenFit && !(mouseActive && profile.mouseEnabled))
            if mouseActive {
                MouseSurface(mode: profile.mouseMode, sensitivity: profile.mouseSensitivity, gestures: profile.gestures ?? TouchGestures(), acceptsTouch: profile.mouseEnabled)
                    .ignoresSafeArea().allowsHitTesting(profile.mouseEnabled)
            }
            if editing { Color.black.opacity(0.18).ignoresSafeArea() }
            GeometryReader { area in
                ZStack {
                    if (showButtons && !controllerHidden) || editing {
                        ForEach(profile.sticks) { stick in joystick(stick, in: area.size).allowsHitTesting(!gamePaused || editing) }
                    }
                    if (showButtons && !controllerHidden) || editing {
                        ForEach(profile.buttons) { button in
                            control(button, in: area.size)
                                .opacity(profile.opacity ?? 0.85)
                                .allowsHitTesting(!gamePaused || editing)
                        }
                    }
                    if let wheel { ControlWheelDrawing(selection: wheel).allowsHitTesting(false).zIndex(2) }
                    if menuOpen || editing { menuPanel(in: area.size) }
                    menuHandle(in: area.size)
                    if launchReady && !editing && !menuOpen && currentGame.speedPill == true { speedPill(in: area.size) }
                    if launchReady && !editing && (warmingShaders || memoryWarningUntil > lastTick || pipelinesUntil > lastTick || frameSpikeUntil > lastTick || batteryCapApplied == true) {
                        VStack(spacing: 4) {
                            if warmingShaders { Label("Shader warm-up", systemImage: "flame.fill").foregroundColor(HollowStyle.mint) }
                            if memoryWarningUntil > lastTick { Text("Memory pressure") }
                            if pipelinesUntil > lastTick { Text("Building graphics pipelines") }
                            if frameSpikeUntil > lastTick { Text("Frame-time spike") }
                            if batteryCapApplied == true { Text("Battery saver · 30 FPS") }
                        }.font(.caption2.bold()).padding(6).foregroundColor(.white)
                         .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 8))
                         .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                         .padding(.top, 44).allowsHitTesting(false)
                    }
                    if debuggingInput {
                        Text(inputStatus).font(.system(.caption2, design: .monospaced)).padding(6).background(Color.black.opacity(0.75)).foregroundColor(.green).allowsHitTesting(false)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    }
                    if showPerformance && launchReady && !editing {
                        HollowPerformanceHUD(reply: performance).padding(8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: performanceAlignment)
                            .allowsHitTesting(false)
                    }
                    if showPins && launchReady && !editing && !pinnedReadouts.isEmpty {
                        HollowPinnedHUD(rows: pinnedReadouts).padding(8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: pinnedAlignment)
                            .allowsHitTesting(false)
                    }
                }
                .coordinateSpace(name: "playerControls")
                .onAppear { updateArea(area.size) }
                .onChange(of: area.size) { updateArea($0) }
            }.padding(8)
            if showingKeyboard {
                GameKeyboardCapture(onClose: { showingKeyboard = false })
                    .frame(width: 1, height: 1).allowsHitTesting(false)
            }
        }
    }

    private var connectedSurface: some View {
        gameSurface
        .ignoresSafeArea(.keyboard)
        .onChange(of: showingKeyboard) { _ in syncMouseMode() }
        .onChange(of: launchReady) { _ in syncMouseMode() }
        .onChange(of: showingController) { _ in syncMouseMode() }
        .onChange(of: showingTools) { _ in syncMouseMode() }
        .onChange(of: editing) { _ in syncMouseMode() }
        .onChange(of: showingGestures) { _ in syncMouseMode() }
        .onChange(of: showingScreenFit) { _ in syncMouseMode() }
        .onChange(of: menuOpen) { _ in configureController() }
        .onChange(of: gamePaused) { _ in PlayerRuntime.setMouseEnabled(mouseActive); configureController() }
        .simultaneousGesture(TapGesture().onEnded { controllerHidden = false }, including: controllerHidden ? .all : .none)
        .onReceive(controllerInput.activity) { if showButtons { controllerHidden = true } }
        .onReceive(controllerInput.shortcuts, perform: handleControllerShortcut)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            URLCache.shared.removeAllCachedResponses()
            GameCover.cache.removeAllObjects()
            if currentGame.pressureWarning == true { memoryWarningUntil = Date().addingTimeInterval(5) }
        }
        .alert("Game Actions", isPresented: Binding(get: { actionMessage != nil }, set: { if !$0 { actionMessage = nil } })) {
            Button("OK") { actionMessage = nil }
        } message: { Text(actionMessage ?? "") }
        .sheet(isPresented: $sharingScreenshot) {
            if let screenshot { ShareFiles(items: [screenshot]) }
        }
    }

    var body: some View {
        connectedSurface
        .sheet(isPresented: $showingScreenFit) {
            ScreenFitEditor(initial: screenFit, aspect: session.aspectRatio, portrait: portraitControls) { fit in
                guard library.saveScreenFit(fit, for: session.id) else { return false }
                screenFit = fit
                return true
            }
        }
        .sheet(isPresented:$showingGestures) {
            GestureEditor(value:profile.gestures ?? TouchGestures(),onSave:{ value in
                profile.gestures=value
                if value.secondFingerButton != nil || value.enabled || value.edgeScroll != nil || value.cameraLook != nil { profile.mouseMode = "trackpad"; profile.setMouseEnabled(true) }
                _ = saveLayout(profile, visible: showButtons)
            })
        }
        .sheet(isPresented:$showingController,onDismiss:{
            loadLayout()
        }) {
            ControllerEditor(profile:profile.controller ?? ControllerProfile(),onSave:{ updated in
                var value=profile; value.controller=updated
                if updated.hideTouchOnInput != true { controllerHidden = false }
                _ = saveLayout(value, visible: showButtons)
            })
        }
        .onReceive(heartbeat) { now in
            guard phase == .active else { return }
            configureController()
            if launchReady {
                _ = ToolsBridge.send(["action": "tick"])
                if !showingTools && !editing && !showingKeyboard && !showingController && !showingGestures && !showingScreenFit {
                    let changed = toolsState.sampleWatches { stat in
                        guard let target = ToolsBridge.target(stat) else { return nil }
                        return ToolsBridge.send(["action": "read", "target": target]).rows?.first
                    }
                    if changed && toolsState.openToolsOnChange {
                        toolsState.tab = "console"
                        menuOpen = false; showingTools = true
                    }
                }
            }
            if now.timeIntervalSince(lastTick) >= 1 {
                lastTick = now
                let status = ToolsBridge.send(["action": "status", "pipelineStats": currentGame.frameSpikeHUD == true || warmingShaders])
                if let speed = status.speed { gameSpeed = speed }
                gameMuted = status.muted
                if let paused = status.playbackPaused { gamePaused = paused }
                if showPerformance { performance = status }
                if let count = status.pipelineCount {
                    if let previous = pipelineCount, count > previous { pipelinesUntil = now.addingTimeInterval(2) }
                    pipelineCount = count
                }
                if framePulse.consumedSpike() { frameSpikeUntil = now.addingTimeInterval(2) }
                if showPins {
                    let pins = library.games.first { $0.id == session.id }?.savedCheats ?? []
                    pinnedReadouts = pinMonitor.poll(pins)
                }
                if !launchReady, status.ready == true {
                    launchReady = true; library.journal(session.game, status: "running")
                    library.markPlayed(session.id, launchSettings: WorkingLaunchSettings(session.game))
                    applyLaunchOptions()
                    if currentGame.frameSpikeHUD == true { framePulse.start() }
                    let file = library.saveURL(session.game).appendingPathComponent(".hollow-cover.png")
                    if !session.game.pack.needsKey && !FileManager.default.fileExists(atPath: file.path),
                       (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) == nil {
                        _ = ToolsBridge.send(["action": "game_icon"])
                    }
                }
                if launchReady {
                    applyBatterySaver(status)
                    if currentGame.frameLimit == nil || currentGame.frameLimit == 0,
                       !gamePaused, batteryCapApplied != true, gameSpeed == 1,
                       !menuOpen, !showingTools, !showingKeyboard, !editing,
                       let renderer = status.renderer, let fps = status.fps, fps.isFinite, fps > 0 && fps <= 240 {
                        activeRenderer = renderer
                        rendererSampleCount += 1
                        rendererFPS += (fps - rendererFPS) / Double(rendererSampleCount)
                    }
                }
            }
            if debuggingInput {
                let keys = GameInput.debugKeys.sorted().joined(separator: ", ")
                let axes = GameInput.axes.sorted { $0.key < $1.key }.map { "\($0.key)=\(String(format: "%.2f", $0.value))" }.joined(separator: " ")
                let mouse = GameInput.mouseButtons.sorted().map(GameInput.mouseName).joined(separator: ", ")
                inputStatus = "Keys: \(keys)\nAxes: \(axes)\nMouse held: \(mouse)\n\(GameInput.pointerMotion) · \(GameInput.lastMouseEvent)"
            }
        }
        .sheet(item: $selected) { button in
            ControlButtonEditor(button: button, onSave: { edited in
                if let index = profile.buttons.firstIndex(where: { $0.id == edited.id }) { profile.buttons[index] = edited }
                selected = nil
            }, onDelete: {
                profile.buttons.removeAll { $0.id == button.id }
                selected = nil
            }, onCancel: { selected = nil })
        }
        .sheet(isPresented: $editingJoystick) {
                JoystickEditor(joystick: profile.sticks.first { $0.id == editingStickID } ?? JoystickControl(), onSave: { updated in
                    if profile.joystick?.id == updated.id { profile.joystick = updated }
                    else if let index=profile.additionalJoysticks?.firstIndex(where: { $0.id == updated.id }) { profile.additionalJoysticks?[index]=updated }
                    if updated.mode == "floating" { profile.mouseEnabled = false }
                    editingJoystick = false
                }, onDelete: {
                    if profile.joystick?.id == editingStickID { profile.joystick=nil }
                    profile.additionalJoysticks?.removeAll { $0.id == editingStickID }; editingJoystick=false
                }, onCancel: { editingJoystick = false })
        }
        .sheet(isPresented: $showingTools, onDismiss: {
            syncMouseMode()
        }) { GameTools(gameID: session.id, state: toolsState) }
        .onAppear {
            controllerInput.readRumble = { ToolsBridge.send(["action": "controller_vibration"]) }
            toolsState.setSearchActive(phase == .active, send: ToolsBridge.send)
            GameInput.outputDevice = profile.controller?.enabled == true ? 0 : nil
            UIApplication.shared.isIdleTimerDisabled = keepAwake
            syncMouseMode()
        }
        .onDisappear {
            framePulse.stop()
            storeRendererSample()
            toolsState.setSearchActive(false)
            controllerInput.stop()
            GameInput.release()
            if gamePaused { _ = ToolsBridge.send(["action": "playback_pause", "enabled": false]) }
            PlayerRuntime.setMouseEnabled(false)
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: phase) { value in
            toolsState.setSearchActive(value == .active)
            UIApplication.shared.isIdleTimerDisabled = keepAwake && value == .active
            if value != .active {
                framePulse.stop()
                controllerInput.stop()
                showingKeyboard = false
                PlayerRuntime.setMouseEnabled(false)
                GameInput.release()
                library.journal(session.game, status: launchReady ? "backgrounded" : "starting")
                if wasActive { storeRendererSample(); library.markPlayed(session.id, seconds: Date().timeIntervalSince(sessionStart)); wasActive = false }
            } else {
                wasActive = true; sessionStart = Date(); syncMouseMode()
                if launchReady {
                    if currentGame.frameSpikeHUD == true { framePulse.start() }
                    library.journal(session.game, status: "running")
                }
            }
        }
    }

    private var menuContents: some View {
        VStack(alignment: .leading, spacing: 12) {
            if editing {
                Text("Drag controls to move them. Tap one to edit its inputs or size.").font(.caption)
                HStack(spacing: 14) {
                    Button("Cancel") { cancelEdit() }
                    Button("Add Button") {
                        guard profile.buttons.count < 32 else { return }
                        let button = ControlButton(label: "Space", key: "Space", x: 0.5, y: 0.5)
                        profile.buttons.append(button)
                        selected = button
                    }.disabled(profile.buttons.count >= 32)
                    Button("Save") {
                        if saveLayout(profile, visible: showButtons) {
                            editing = false
                            menuOpen = false
                            original = nil
                            syncMouseMode()
                        }
                    }
                }
                HStack(spacing: 14) {
                    Button("Add Joystick") {
                        guard profile.sticks.count < 4 else { return }
                        var stick=JoystickControl(); stick.identifier=UUID()
                        stick.x=profile.sticks.isEmpty ? 0.2 : 0.8
                        stick.zone=profile.sticks.isEmpty ? "left" : "right"
                        stick.axis=profile.sticks.isEmpty ? 0 : 2
                        if profile.joystick == nil { profile.joystick=stick } else { profile.additionalJoysticks=(profile.additionalJoysticks ?? [])+[stick] }
                        editingStickID=stick.id
                        editingJoystick = true
                    }.disabled(profile.sticks.count >= 4)
                    Button("Add Wheel") {
                        guard profile.buttons.count < 32 else { return }
                        let wheel = ControlButton(label: "Actions", key: "Space", x: 0.7, y: 0.72, behavior: "wheel",
                                                  wheelKeys: ["Enter", "Escape", "Tab", "Space"])
                        profile.buttons.append(wheel)
                        selected = wheel
                    }.disabled(profile.buttons.count >= 32)
                    Button("Reset Buttons") { resetButtons() }
                }
            } else {
                HStack(spacing: 16) {
                    Button(showButtons && !controllerHidden ? "Hide Controls" : "Show Controls", action: toggleTouchControls)
                    Button(profile.mouseEnabled ? "Mouse: On" : "Mouse: Off") {
                        var updated = profile
                        updated.setMouseEnabled(!updated.mouseEnabled)
                        if saveLayout(updated, visible: showButtons) {
                            profile = updated
                            syncMouseMode()
                            menuOpen = false
                        }
                    }
                }
                if profile.sticks.contains(where: { $0.mode == "floating" }) {
                    Text("Floating joysticks use their assigned touch regions. Touch mouse mode is off.").font(.caption)
                }
                Button("Edit Controls") {
                    GameInput.release()
                    PlayerRuntime.setMouseEnabled(false)
                    original = profile
                    originalVisibility = showButtons
                    editing = true
                }
                Menu {
                    Button("Default") { layoutName = nil; loadLayout(); menuOpen = false }
                    ForEach(["Dialogue", "Combat"], id: \.self) { name in
                        Button(name) { layoutName = name; loadLayout(); menuOpen = false }
                    }
                } label: { Label(layoutName ?? "Default Layout", systemImage: "rectangle.on.rectangle") }
                Group {
                    Button("Keyboard") { GameInput.release(); PlayerRuntime.setMouseEnabled(false); menuOpen = false; showingKeyboard = true }.disabled(!launchReady)
                    Button("Controller Bindings") { controllerInput.stop(); GameInput.release(); PlayerRuntime.configureController(true); menuOpen=false; showingController=true }
                    Button("Touch Gestures") { controllerInput.stop(); GameInput.release(); menuOpen=false; showingGestures=true }
                    Button {
                        controllerInput.stop()
                        GameInput.release()
                        menuOpen = false
                        showingScreenFit = true
                    } label: {
                        Label("Screen Fit", systemImage: "rectangle.inset.filled")
                    }.disabled(!launchReady)
                }
                Group {
                    Button(debuggingInput ? "Hide Input Monitor" : "Show Input Monitor") { debuggingInput.toggle(); menuOpen = false }
                    Button(showPerformance ? "Hide Performance HUD" : "Show Performance HUD") { showPerformance.toggle(); menuOpen = false }
                    Button(showPins ? "Hide Pinned Monitor" : "Show Pinned Monitor") { showPins.toggle(); menuOpen = false }
                }
                Button("Release All Inputs") { controllerInput.stop(); GameInput.release() }
                playbackControls.disabled(!launchReady)
                Button(savingBackup ? "Backing Up…" : "Backup Saves Now", action: backupNow).disabled(savingBackup || !launchReady)
                Button("Take Screenshot", action: takeScreenshot).disabled(!launchReady)
                if warmingShaders {
                    Button("Finish Shader Warm-Up") { warmingShaders = false; menuOpen = false }
                }
                Button(action: togglePlaybackPause) {
                    Label(gamePaused ? "Resume Game" : "Pause Game", systemImage: gamePaused ? "play.fill" : "pause.fill")
                }.disabled(!launchReady)
                Button {
                    GameInput.release()
                    PlayerRuntime.setMouseEnabled(false)
                    menuOpen = false
                    showingTools = true
                } label: { Label("Game Tools · Cheats & Console", systemImage: "slider.horizontal.3") }
                if profile.mouseEnabled {
                    HStack(spacing: 16) {
                        Button(profile.mouseMode == "trackpad" ? "Trackpad" : "Direct Touch") {
                            var updated = profile
                            updated.mouseMode = updated.mouseMode == "trackpad" ? "direct" : "trackpad"
                            if saveLayout(updated, visible: showButtons) {
                                GameInput.release()
                                profile = updated
                                menuOpen = false
                            }
                        }
                        Button("Scroll ↑") { GameInput.scroll(1) }
                        Button("Scroll ↓") { GameInput.scroll(-1) }
                    }
                    HStack(spacing: 12) {
                        KeySurface(title: "Left Click", key: "Mouse Left").frame(width: 84, height: 44)
                        KeySurface(title: "Right Click", key: "Mouse Right").frame(width: 88, height: 44)
                    }
                }
                Text("Drag the ⋯ button to move it. Tap it to close this menu.").font(.caption)
            }
        }
        .padding(12).foregroundColor(.white)
        .background(Color.black.opacity(0.8)).cornerRadius(12)
    }

    private var playbackControls: some View {
        HStack(spacing: 16) {
            Menu {
                ForEach([0.5, 1, 1.5, 2, 3], id: \.self) { speed in
                    Button(speed == 1 ? "Normal Speed" : String(format: "%g×", speed)) { setGameSpeed(speed) }
                }
            } label: {
                Label(String(format: "Speed %g×", gameSpeed), systemImage: "speedometer")
            }
            Button(action: toggleGameMute) {
                Label(gameMuted == true ? "Unmute" : "Mute", systemImage: gameMuted == true ? "speaker.wave.2" : "speaker.slash")
            }.disabled(gameMuted == nil)
        }
    }

    private func handleControllerShortcut(_ shortcut: ControllerShortcut) {
        guard controllerActive, !menuOpen || shortcut == .menu else { return }
        switch shortcut {
        case .menu: menuOpen.toggle()
        case .pause: togglePlaybackPause()
        case .fastForward: setGameSpeed(gameSpeed == 2 ? 1 : 2)
        case .mute: toggleGameMute()
        case .touchControls: toggleTouchControls()
        }
    }

    private func toggleTouchControls() {
        if controllerHidden { controllerHidden = false; menuOpen = false; return }
        guard saveLayout(profile, visible: !showButtons) else { return }
        controllerInput.releaseGameplay()
        GameInput.release()
        showButtons.toggle()
        menuOpen = false
    }

    private func setGameSpeed(_ speed: Double) {
        let reply = ToolsBridge.send(["action": "options", "speed": speed])
        if let applied = reply.speed { gameSpeed = applied }
    }

    private func speedPill(in size: CGSize) -> some View {
        let width: CGFloat = 94, height: CGFloat = 44
        let dx = max(1, size.width - width), dy = max(1, size.height - height)
        return Menu {
            ForEach([0.5, 1, 2, 3], id: \.self) { speed in
                Button(String(format: "%g×", speed)) { setGameSpeed(speed) }
            }
        } label: {
            Label(String(format: "%g×", gameSpeed), systemImage: "speedometer")
                .font(.caption.bold()).foregroundColor(.white)
                .frame(width: width, height: height).background(Color.black.opacity(0.65), in: Capsule())
        }
        .simultaneousGesture(DragGesture(minimumDistance: 8, coordinateSpace: .named("playerControls"))
            .updating($speedPillTranslation) { value, state, _ in state = value.translation }
            .onEnded { value in
                speedPillX = min(1, max(0, speedPillX + Double(value.translation.width / dx)))
                speedPillY = min(1, max(0, speedPillY + Double(value.translation.height / dy)))
            })
        .position(x: width / 2 + min(dx, max(0, dx * CGFloat(speedPillX) + speedPillTranslation.width)),
                  y: height / 2 + min(dy, max(0, dy * CGFloat(speedPillY) + speedPillTranslation.height)))
    }

    private func backupNow() {
        savingBackup = true
        let vault = library.vault, id = session.id
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try vault.backup(id, label: "Manual backup during play") }
            DispatchQueue.main.async {
                savingBackup = false
                switch result {
                case .success(let snapshot):
                    actionMessage = snapshot.omittedLinks == nil ? "Backup created." : "Backup created. Linked entries were skipped."
                case .failure(let error): actionMessage = error.localizedDescription
                }
            }
        }
    }
    private func takeScreenshot() {
        let id = UUID().uuidString.lowercased()
        let folder = library.saveURL(session.game).appendingPathComponent("screenshots", isDirectory: true)
        do {
            let file = folder.appendingPathComponent(id + ".png")
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath: folder.path)) == nil else {
                throw PackError.invalid("Screenshots folder is a symbolic link.")
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let result = ToolsBridge.send(["action": "screenshot", "filename": id])
            guard result.ok else { throw PackError.invalid(result.message ?? "Could not capture the game.") }
            let output = library.saves.deletingLastPathComponent().appendingPathComponent("GodotPlayerScreenshots")
            let gameFolder = output.appendingPathComponent(session.id.uuidString)
            for directory in [output, gameFolder] {
                guard (try? FileManager.default.destinationOfSymbolicLink(atPath: directory.path)) == nil else {
                    throw PackError.invalid("Screenshot output folder is a symbolic link.")
                }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let image = gameFolder.appendingPathComponent(file.lastPathComponent)
            try FileManager.default.moveItem(at: file, to: image)
            screenshot = image
            menuOpen = false
            sharingScreenshot = true
        } catch { actionMessage = error.localizedDescription }
    }
    private func applyLaunchOptions() {
        var options: [String: Any] = ["action": "options"]
        if let volume = currentGame.audioPercent, (0...100).contains(volume) { options["audioPercent"] = volume }
        if !session.safeLaunch, let scale = currentGame.scale3D, (0.5...1).contains(scale) {
            options["scale3D"] = scale
            options["upscaler"] = currentGame.upscaler ?? 0
        }
        if options.count > 1 { _ = ToolsBridge.send(options) }
        if let mix = currentGame.mixAudio {
            do { try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: mix ? .mixWithOthers : []) }
            catch { NSLog("Could not apply Hollow audio session: %@", error.localizedDescription) }
        }
    }
    private func applyBatterySaver(_ status: ToolReply) {
        let state = ProcessInfo.processInfo
        let cap = currentGame.batterySaver == true && (state.isLowPowerModeEnabled || state.thermalState == .serious || state.thermalState == .critical)
        guard batteryCapApplied != cap else { return }
        let limit = session.game.frameLimit ?? 0
        let restoring = !cap && batteryRestoreScale != nil
        let reduceScale = cap && !session.safeLaunch && currentGame.batteryScale3D == true && session.game.pack.major == 4
        var graphics: [String: Any] = ["action": "options"]
        if reduceScale, let scale = status.scale3D, scale.isFinite, scale > 0.5 && scale <= 1 {
            let base = currentGame.scale3D ?? scale
            batteryRestoreScale = base
            batteryRestoreMode = currentGame.scale3D == nil ? status.upscaler : currentGame.upscaler
            graphics["scale3D"] = max(0.5, base - 0.15)
            graphics["upscaler"] = 0
        } else if restoring, let original = batteryRestoreScale {
            graphics["scale3D"] = original
            graphics["upscaler"] = batteryRestoreMode ?? 0
        }
        if cap || limit != 0 || batteryCapApplied == true {
            guard ToolsBridge.send(["action": "options", "fps": cap ? 30 : limit]).ok else { return }
        }
        if graphics.count > 1 { _ = ToolsBridge.send(graphics) }
        if restoring { batteryRestoreScale = nil; batteryRestoreMode = nil }
        batteryCapApplied = cap
    }
    private func storeRendererSample() {
        defer { rendererFPS = 0; rendererSampleCount = 0 }
        guard rendererSampleCount >= 12, let activeRenderer, ["mobile", "gl_compatibility"].contains(activeRenderer) else { return }
        // Safe Launch and offload/reinstall may leave the saved selection
        // different from the renderer used for this run.
        var game = currentGame
        var samples = game.rendererSamples ?? [:]
        samples[activeRenderer] = rendererFPS
        game.rendererSamples = samples
        game.lastRendererSample = activeRenderer
        library.update(game)
    }

    private func toggleGameMute() {
        guard let muted = gameMuted else { return }
        let reply = ToolsBridge.send(["action": "options", "muted": !muted])
        if reply.ok { gameMuted = reply.muted }
    }

    private func togglePlaybackPause() {
        if !gamePaused {
            controllerInput.releaseGameplay()
            GameInput.release()
        }
        let reply = ToolsBridge.send(["action": "playback_pause", "enabled": !gamePaused])
        if let paused = reply.playbackPaused { gamePaused = paused; menuOpen = false }
    }

    private func menuPoint(in size: CGSize) -> CGPoint {
        CGPoint(x: min(max(22, 22 + CGFloat(menuX) * max(0, size.width - 44) + menuTranslation.width), max(22, size.width - 22)),
                y: min(max(22, 22 + CGFloat(menuY) * max(0, size.height - 44) + menuTranslation.height), max(22, size.height - 22)))
    }
    private var performanceAlignment: Alignment {
        switch hudCorner {
        case "topRight": return .topTrailing
        case "bottomLeft": return .bottomLeading
        case "bottomRight": return .bottomTrailing
        default: return .topLeading
        }
    }
    private var pinnedAlignment: Alignment {
        switch hudCorner {
        case "topRight": return .bottomLeading
        case "bottomLeft": return .topTrailing
        case "bottomRight": return .topLeading
        default: return .bottomTrailing
        }
    }

    private func joystickPoint(_ joystick: JoystickControl, in size: CGSize) -> CGPoint {
        let radius = CGFloat(joystick.diameter / 2)
        return CGPoint(x: min(max(radius, CGFloat(joystick.x) * size.width), max(radius, size.width - radius)),
                       y: min(max(radius, CGFloat(joystick.y) * size.height), max(radius, size.height - radius)))
    }

    @ViewBuilder
    private func joystick(_ stick: JoystickControl, in size: CGSize) -> some View {
        if editing {
            EditableControl(button: ControlButton(label: "Joystick", key: stick.mode == "floating" ? "Floating" : "Fixed",
                                                  x: stick.x, y: stick.y, width: stick.diameter, height: stick.diameter),
                            center: joystickPoint(stick, in: size), area: size,
                            onSelect: { editingStickID=stick.id; editingJoystick = true }, onMove: { point in
                let x=Double(point.x / max(1,size.width)), y=Double(point.y / max(1,size.height))
                if profile.joystick?.id == stick.id { profile.joystick?.x=x; profile.joystick?.y=y }
                else if let index=profile.additionalJoysticks?.firstIndex(where:{$0.id == stick.id}) { profile.additionalJoysticks?[index].x=x; profile.additionalJoysticks?[index].y=y }
            })
        } else if stick.mode == "floating" {
            JoystickSurface(configuration: stick, hapticStyle: currentGame.controls.effectiveHapticStyle).frame(width: size.width, height: size.height)
        } else {
            JoystickSurface(configuration: stick, hapticStyle: currentGame.controls.effectiveHapticStyle)
                .frame(width: CGFloat(stick.diameter), height: CGFloat(stick.diameter))
                .position(joystickPoint(stick, in: size))
        }
    }

    private func menuHandle(in size: CGSize) -> some View {
        Button {
            if !editing { menuOpen.toggle() }
        } label: {
            Image(systemName: editing ? "arrow.up.left.and.arrow.down.right" : (menuOpen ? "xmark" : "ellipsis"))
                .font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
                .frame(width: 44, height: 44)
                .background(Color.black.opacity(menuOpen || editing ? 0.65 : 0.25)).clipShape(Circle())
                .overlay(alignment: .bottomTrailing) {
                    if gamePaused {
                        Image(systemName: "pause.circle.fill").font(.system(size: 14)).foregroundColor(.white)
                            .background(Color.black, in: Circle()).allowsHitTesting(false)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(editing ? "Move controls menu" : (menuOpen ? "Close controls menu" : "Open controls menu"))
        .accessibilityValue(gamePaused ? "Game paused" : "")
        .accessibilityHint("Drag to move away from the game's buttons")
        .simultaneousGesture(DragGesture(minimumDistance: 8, coordinateSpace: .named("playerControls"))
            .updating($menuTranslation) { value, state, _ in state = value.translation }
            .onEnded { value in
                let x = 22 + CGFloat(menuX) * max(0, size.width - 44) + value.translation.width
                let y = 22 + CGFloat(menuY) * max(0, size.height - 44) + value.translation.height
                menuX = Double(min(1, max(0, (x - 22) / max(1, size.width - 44))))
                menuY = Double(min(1, max(0, (y - 22) / max(1, size.height - 44))))
            })
        .position(menuPoint(in: size))
    }

    private func menuPanel(in size: CGSize) -> some View {
        let point = menuPoint(in: size)
        let width = min(340, size.width)
        let height = min(menuHeight, max(44, size.height - 56))
        let top = point.y + 28 + height <= size.height ? point.y + 28 : point.y - 28 - height
        return ScrollView {
            menuContents.background(GeometryReader { measured in
                Color.clear.preference(key: MenuHeight.self, value: measured.size.height).allowsHitTesting(false)
            })
        }
        .frame(width: width, height: height)
        .onPreferenceChange(MenuHeight.self) { menuHeight = $0 }
        .position(x: min(max(width / 2, point.x), max(width / 2, size.width - width / 2)),
                  y: min(max(height / 2, top + height / 2), max(height / 2, size.height - height / 2)))
    }

    @ViewBuilder
    private func control(_ button: ControlButton, in size: CGSize) -> some View {
        let center = position(button, in: size)
        if editing {
            EditableControl(button: button, center: center, area: size, onSelect: { selected = button }, onMove: { point in
                if let index = profile.buttons.firstIndex(where: { $0.id == button.id }) {
                    profile.buttons[index].x = Double(point.x / max(1, size.width))
                    profile.buttons[index].y = Double(point.y / max(1, size.height))
                    profile.buttons[index].constrain()
                }
            })
        } else if button.behavior == "wheel" {
            let keys = button.wheelKeys ?? ["Up", "Right", "Down", "Left"]
            let radius = max(24, min(92, min(size.width, size.height) / 2 - 4))
            let anchor = CGPoint(x: min(max(radius, center.x), max(radius, size.width - radius)),
                                 y: min(max(radius, center.y), max(radius, size.height - radius)))
            Text(button.label)
                .font(.subheadline.bold()).lineLimit(1).foregroundColor(.white)
                .frame(width: button.width, height: button.height)
                .background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.teal, lineWidth: 1))
                .contentShape(Rectangle())
                .accessibilityLabel("\(button.label), action wheel")
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("playerControls"))
                    .updating($wheel) { value, state, _ in
                        state = ControlWheelSelection(keys: keys, center: anchor, radius: radius, point: value.location)
                    }
                    .onEnded { value in
                        guard hypot(value.translation.width, value.translation.height) > 16,
                              let key = ControlWheelSelection(keys: keys, center: anchor, radius: radius, point: value.location).activeKey else { return }
                        playControlHaptic(currentGame.controls.effectiveHapticStyle)
                        GameInput.key(key, pressed: true); GameInput.key(key, pressed: false)
                    })
                .position(center)
        } else {
            KeySurface(title: button.label, key: button.key, configuration: button, highContrast: profile.highContrast == true, hapticStyle: currentGame.controls.effectiveHapticStyle)
                .frame(width: CGFloat(button.width), height: CGFloat(button.height))
                .position(center)
        }
    }

    private func position(_ button: ControlButton, in size: CGSize) -> CGPoint {
        CGPoint(x: min(max(CGFloat(button.width) / 2, CGFloat(button.x) * size.width), max(CGFloat(button.width) / 2, size.width - CGFloat(button.width) / 2)),
                y: min(max(CGFloat(button.height) / 2, CGFloat(button.y) * size.height), max(CGFloat(button.height) / 2, size.height - CGFloat(button.height) / 2)))
    }

    private func cancelEdit() {
        if let original = original { profile = original }
        showButtons = originalVisibility
        original = nil
        editing = false
        menuOpen = false
        syncMouseMode()
    }

    private func updateArea(_ size: CGSize) {
        let newOrientation = (size.height > size.width) != portraitControls || controlArea == .zero
        controlArea = size
        guard size.width > 0 && size.height > 0 else { return }
        if currentGame.separateOrientationControls == true && newOrientation {
            if editing { cancelEdit() }
            loadLayout()
        }
        if needsInitialLayout && (currentGame.controlLayouts ?? [:]).isEmpty {
            resetButtons()
        }
        needsInitialLayout = false
    }

    private func resetButtons() {
        profile.buttons = ControlProfile.legacy(directions: session.game.directionKeys, extras: session.game.extraKeys,
                                               areaWidth: Double(max(1, controlArea.width)), areaHeight: Double(max(1, controlArea.height))).buttons
    }
}

struct ScreenFitEditor: View {
    let aspect: Double
    let portrait: Bool
    let apply: (GameScreenFit) -> Bool
    @State private var draft: GameScreenFit
    @State private var saveFailed = false
    @Environment(\.dismiss) private var dismiss

    init(initial: GameScreenFit, aspect: Double, portrait: Bool, apply: @escaping (GameScreenFit) -> Bool) {
        _draft = State(initialValue: initial)
        self.aspect = aspect
        self.portrait = portrait
        self.apply = apply
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    FitPreview(settings: draft, aspect: aspect, portrait: portrait)
                        .frame(height: 130)
                        .listRowBackground(Color.clear)
                }
                Section {
                    Picker("Screen edges", selection: $draft.edges) {
                        ForEach(GameScreenFit.Edges.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Aspect ratio", selection: $draft.aspect) {
                        ForEach(GameScreenFit.Aspect.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text("Keep Inside Safe Area moves the game clear of the notch and rounded corners. Game’s Aspect Ratio fits the game’s own proportions.")
                }
                Section {
                    LabeledSlider(title: "Game size", valueLabel: "\(Int((draft.scale * 100).rounded()))%",
                                  value: $draft.scale, limits: 0.6...1, step: 0.05)
                    LabeledSlider(title: "Extra margin", valueLabel: "\(Int(draft.margin.rounded())) pt",
                                  value: $draft.margin, limits: 0...48, step: 2)
                } footer: {
                    Text("Game size changes how much of the display the game uses. Extra margin adds space on every side.")
                }
                Section {
                    Button("Reset to Defaults") { draft = GameScreenFit() }
                }
            }
            .navigationTitle("Screen Fit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        if apply(draft) { dismiss() } else { saveFailed = true }
                    }.fontWeight(.semibold)
                }
            }
            .alert("Couldn’t save screen fit", isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            }
        }.navigationViewStyle(StackNavigationViewStyle()).tint(HollowStyle.accent)
    }
}

private struct LabeledSlider: View {
    let title: String
    let valueLabel: String
    @Binding var value: Double
    let limits: ClosedRange<Double>
    let step: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title)
                Spacer()
                Text(valueLabel).monospacedDigit().foregroundColor(.secondary)
            }.accessibilityHidden(true)
            Slider(value: $value, in: limits, step: step)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(valueLabel))
        }
    }
}

private struct FitPreview: View {
    let settings: GameScreenFit
    let aspect: Double
    let portrait: Bool

    var body: some View {
        GeometryReader { area in
            let ratio: CGFloat = portrait ? 0.52 : 2.1
            let width = min(area.size.width, area.size.height * ratio)
            let height = width / ratio
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            let safe = portrait
                ? CGRect(x: 0, y: height * 0.10, width: width, height: height * 0.84)
                : bounds.insetBy(dx: width * 0.06, dy: 0)
            let viewport = GameViewport.layout(in: bounds, safeArea: safe, gameAspect: aspect, settings: settings)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14).fill(HollowStyle.ink)
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [HollowStyle.brand, HollowStyle.mint.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: viewport.width, height: viewport.height)
                    .position(x: viewport.midX, y: viewport.midY)
                Rectangle().strokeBorder(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(width: safe.width, height: safe.height)
                    .position(x: safe.midX, y: safe.midY)
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(HollowStyle.accent.opacity(0.65), lineWidth: 1))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.accessibilityLabel("Example screen fit preview")
    }
}

private final class FramePulse: NSObject, ObservableObject {
    private var link: CADisplayLink?
    private var previous: CFTimeInterval?
    private var spike = false
    func start() {
        guard link == nil else { return }
        let sampled = CADisplayLink(target: self, selector: #selector(frame(_:)))
        sampled.add(to: .main, forMode: .common)
        link = sampled
    }
    func stop() {
        link?.invalidate()
        link = nil
        previous = nil
        spike = false
    }
    func consumedSpike() -> Bool {
        defer { spike = false }
        return spike
    }
    @objc private func frame(_ link: CADisplayLink) {
        if let previous, link.timestamp - previous >= 0.075 { spike = true }
        previous = link.timestamp
    }
}

private struct ControlWheelSelection {
    let keys: [String]
    let center: CGPoint
    let radius: CGFloat
    let point: CGPoint
    var selectedIndex: Int? {
        guard !keys.isEmpty else { return nil }
        let dx = point.x - center.x, dy = point.y - center.y
        guard hypot(dx, dy) >= radius * 0.28 else { return nil }
        let segment = 2 * Double.pi / Double(keys.count)
        let angle = atan2(Double(dy), Double(dx)) + .pi / 2 + 2 * .pi
        return Int((angle / segment).rounded()) % keys.count
    }
    var activeKey: String? { selectedIndex.flatMap { ControlKeys.sanitized(keys[$0]) } }
}

private struct ControlWheelDrawing: View {
    let selection: ControlWheelSelection
    var body: some View {
        let radius = selection.radius
        ZStack {
            Circle()
                .fill(Color(red: 0.035, green: 0.07, blue: 0.10).opacity(0.97))
                .shadow(color: .black.opacity(0.65), radius: 11, y: 5)
            Canvas { context, size in
                guard !selection.keys.isEmpty else { return }
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let outer = radius - 3
                let inner = radius * 0.34
                let step = 360.0 / Double(selection.keys.count)
                for index in selection.keys.indices {
                    let middle = Double(index) * step - 90
                    let start = Angle.degrees(middle - step / 2 + 2)
                    let end = Angle.degrees(middle + step / 2 - 2)
                    var segment = Path()
                    segment.addArc(center: center, radius: outer, startAngle: start, endAngle: end, clockwise: false)
                    segment.addArc(center: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
                    segment.closeSubpath()
                    let selected = index == selection.selectedIndex && selection.activeKey != nil
                    let tint = selected ? HollowStyle.mint.opacity(0.76) : HollowStyle.mint.opacity(0.10)
                    context.fill(segment, with: .color(tint))
                    context.stroke(segment, with: .color(HollowStyle.mint.opacity(selected ? 0.9 : 0.23)), lineWidth: 1)
                }
            }
            Image(systemName: selection.activeKey == nil ? "circle.grid.cross" : "checkmark")
                .font(.system(size: max(10, radius * 0.19), weight: .semibold))
                .foregroundColor(HollowStyle.mint)
                .frame(width: radius * 0.58, height: radius * 0.58)
                .background(.thinMaterial, in: Circle())
                .overlay(Circle().stroke(HollowStyle.mint.opacity(0.27), lineWidth: 1))
            ForEach(selection.keys.indices, id: \.self) { index in
                let angle = Double(index) * 2 * .pi / Double(selection.keys.count) - .pi / 2
                let selected = index == selection.selectedIndex && selection.activeKey != nil
                Text(selection.keys[index] == "None" ? "–" : selection.keys[index])
                    .font(.system(size: max(9, radius * 0.13), weight: .bold, design: .rounded))
                    .foregroundColor(selected ? HollowStyle.ink : Color.white.opacity(0.92))
                    .lineLimit(1).minimumScaleFactor(0.65).frame(width: radius * 0.53)
                    .position(x: radius + radius * 0.67 * CGFloat(cos(angle)), y: radius + radius * 0.67 * CGFloat(sin(angle)))
            }
        }
        .frame(width: radius * 2, height: radius * 2)
        .overlay(Circle().strokeBorder(HollowStyle.mint.opacity(0.34), lineWidth: 1))
        .position(selection.center)
        .accessibilityHidden(true)
    }
}

private struct MenuHeight: PreferenceKey {
    static var defaultValue: CGFloat = 220
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct EditableControl: View {
    let button: ControlButton
    let center: CGPoint
    let area: CGSize
    let onSelect: () -> Void
    let onMove: (CGPoint) -> Void
    @GestureState private var translation = CGSize.zero
    var body: some View {
        VStack(spacing: 2) {
            Text(button.label).lineLimit(1)
            Text(button.key).font(.caption2).lineLimit(1)
        }
        .frame(width: CGFloat(button.width), height: CGFloat(button.height))
        .background(Color.black.opacity(0.75)).foregroundColor(.white)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.yellow, lineWidth: 2))
        .cornerRadius(10)
        .onTapGesture(perform: onSelect)
        .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("playerControls"))
            .updating($translation) { value, state, _ in state = value.translation }
            .onEnded { value in
                onMove(CGPoint(x: min(max(CGFloat(button.width) / 2, center.x + value.translation.width), max(CGFloat(button.width) / 2, area.width - CGFloat(button.width) / 2)),
                               y: min(max(CGFloat(button.height) / 2, center.y + value.translation.height), max(CGFloat(button.height) / 2, area.height - CGFloat(button.height) / 2))))
            })
        .accessibilityLabel("Edit \(button.label), mapped to \(button.key)")
        .accessibilityAddTraits(.isButton)
        .position(x: center.x + translation.width, y: center.y + translation.height)
    }
}

private struct ControlButtonEditor: View {
    @State var button: ControlButton
    let onSave: (ControlButton) -> Void
    let onDelete: () -> Void
    let onCancel: () -> Void
    private var inputs: [String] { HoldSpeedInput.allCases.map(\.rawValue) + ControlKeys.all }
    var body: some View {
        NavigationView {
            Form {
                TextField("Button label", text: $button.label)
                Picker("Input", selection: $button.key) {
                    ForEach(inputs.contains(button.key) ? inputs : [button.key] + inputs, id: \.self) { key in Text(key).tag(key) }
                }
                TextField("Custom key name",text:$button.key).autocapitalization(.none).disableAutocorrection(true)
                if HoldSpeedInput(rawValue: button.key) != nil {
                    Text("Hold to change the game's speed. Release to return to your previous speed.").font(.caption)
                } else {
                    Picker("Behavior", selection: Binding(get: { button.behavior ?? "hold" }, set: { button.behavior = $0 == "hold" ? nil : $0 })) {
                        Text("Hold while touched").tag("hold"); Text("Tap to toggle").tag("toggle"); Text("Repeat while touched").tag("repeat")
                        Text("Quick-action wheel").tag("wheel"); Text("Timed sequence").tag("macro")
                    }
                    if button.behavior == "wheel" {
                        TextField("Wheel keys, comma-separated", text: Binding(get: { (button.wheelKeys ?? ["Up", "Right", "Down", "Left"]).joined(separator: ",") }, set: { button.wheelKeys = $0.components(separatedBy: ",") }))
                        Text("Enter 4 to 8 keys. Touch the button, slide to an action, and lift.").font(.caption)
                    } else if button.behavior == "macro" {
                        ForEach((button.macro ?? []).indices, id: \.self) { index in
                            TextField("Key", text: Binding(get: { button.macro?[index].key ?? "" }, set: { button.macro?[index].key = $0 }))
                            Stepper("Wait \(button.macro?[index].waitMS ?? 0) ms", value: Binding(get: { button.macro?[index].waitMS ?? 0 }, set: { button.macro?[index].waitMS = $0 }), in: 0...2000, step: 25)
                        }
                        Button("Add Step") { button.macro = (button.macro ?? []) + [ControlMacroStep(key: "A", waitMS: 100)] }.disabled((button.macro?.count ?? 0) >= 8)
                        Button("Remove Last Step") { _ = button.macro?.popLast() }.disabled(button.macro?.isEmpty != false)
                    } else {
                        TextField("Additional keys, comma-separated", text: Binding(get: { button.combo?.joined(separator: ",") ?? "" }, set: { value in button.combo = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }))
                        TextField("Extra key on double-tap", text: Binding(get: { button.doubleTapKey ?? "" }, set: { button.doubleTapKey = $0 }))
                        if button.behavior == "repeat" {
                            Slider(value: Binding(get: { button.repeatHz ?? 8 }, set: { button.repeatHz = $0 }), in: 5...30, step: 1)
                            Text("\(Int(button.repeatHz ?? 8)) presses per second").font(.caption)
                        }
                    }
                }
                Section(header: Text("Size")) {
                    Text("Width: \(Int(button.width))")
                    Slider(value: $button.width, in: 44...160, step: 2)
                    Text("Height: \(Int(button.height))")
                    Slider(value: $button.height, in: 44...120, step: 2)
                }
                Button("Delete Button", action: onDelete).foregroundColor(.red)
            }
            .navigationTitle("Edit Button")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        button.label = String(button.label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
                        if button.label.isEmpty { button.label = button.key }
                        button.constrain()
                        onSave(button)
                    }
                }
            }
        }.navigationViewStyle(StackNavigationViewStyle())
    }
}

