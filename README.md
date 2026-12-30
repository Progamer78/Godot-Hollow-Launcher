# Godot Hollow Launcher

I made Hollow because I wanted to play Godot games on my iPhone. Install the launcher once, then import your own games from Files. They run locally with the bundled Godot 3.6.3 and 4.7.2 engines.

**[Download Hollow 0.9.2](https://github.com/Progamer78/Godot-Hollow-Launcher/releases/tag/v0.9.2)** · iOS 15 or later · Unsigned IPA

## Install and play

1. Download the IPA from [Releases](https://github.com/Progamer78/Godot-Hollow-Launcher/releases) and install it with your signing or sideloading setup. Keep the same app identity when updating so iOS keeps your library and saves.
2. In Hollow, tap **Import** and pick a PCK, ZIP, RAR, Godot APK, or game folder. EXE imports read the Godot pack embedded in the file. Extract 7z, split or password-protected RAR, and older solid RAR4 archives before importing.
3. Open the game page and tap **Play Game**. If the game came with separate maps, assets, or data folders, check **Game Files & Companion Folders**.
4. Tap **⋯** in a game for controls, mouse, keyboard, Screen Fit, and Game Tools. You can drag the button out of the way. To switch games, close Hollow from the app switcher and reopen it.

## Controls and display

- Move and remap buttons, add fixed or floating joysticks, or set up an action wheel, turbo, and short macros. You can keep separate portrait and landscape layouts and swap layouts while playing.
- Rebind physical controllers, use a stick as a mouse or scroll wheel, and adjust the stick response. Touch controls can hide when you use a controller.
- Choose **Trackpad** for tap-to-click and relative mouse movement, or **Direct Touch** to click where you touch. **Touch Gestures** has scrolling, camera look, and options for clicking with a second finger.
- **Screen Fit** lets you stay inside the iPhone safe area, resize the game, add margins, and choose an aspect ratio. Find it on the game page or in **⋯**.
- Pause, change game speed, mute, take a screenshot, or make a save backup while playing. Game settings also have volume, frame cap, renderer, and Battery Saver options.

## Library, saves, and game tools

- Search the library, add favorites, group games into collections, and set cover art. Offload large games to free space while keeping their progress.
- **Saves, Backups & Transfers** lists saves in nested folders and lets you browse older backups. You can edit supported text and JSON saves up to 4 MB. Hollow makes a backup before writing your changes.
- Export saves as a ZIP or link a folder in Files for **Save Sync**. For iCloud Drive, choose the same folder and sync name on both devices. If both devices changed their saves, Hollow asks which copy to use. Backups contain save files.
- **Game Tools** has a console, scene inspection, and searches by variable name, value, type, or change. Pin or freeze values you want to keep track of. **Settings & Help** has the performance HUD and pinned-value monitor.

## Compatibility

Complete Godot exports are the best starting point. Required desktop or Android plugins, missing assets, protected packs, and engine differences can stop a game from launching. Compatible Godot 4 C# exports can use the bundled .NET runtime. This release bundles Spine 4.2 and 4.3, plus FMOD 2.03.16.

If a game fails to start, try **Safe Launch** from its game page. If it still fails, export a **Support Report** from the same page. Only import games you trust, since their scripts run inside the app’s sandbox.

## Build an IPA

1. Open [Actions → Build native Godot Player](https://github.com/Progamer78/Godot-Hollow-Launcher/actions/workflows/ios-player.yml) and run the workflow on the branch or tag you want to build. The source for this release is [v0.9.2](https://github.com/Progamer78/Godot-Hollow-Launcher/tree/v0.9.2).
2. Pick the Spine version your games need. Keep **Reuse engine compiler outputs** on for normal builds.
3. Download **GodotPlayer-build-and-tests** from the successful run. It contains `GodotPlayer-unsigned.ipa`.
4. Sign the IPA and its embedded frameworks with your signing tool before installing.

## Contributing

This project is entirely vibe coded. Fixes, pull requests, and forks are welcome.

Hollow is an independent project built with [Godot Engine](https://godotengine.org/). Godot and its dependencies retain their own licenses. See [licenses](licenses/) and the [Spine Runtimes license](https://github.com/EsotericSoftware/spine-runtimes/blob/4.3/LICENSE).
