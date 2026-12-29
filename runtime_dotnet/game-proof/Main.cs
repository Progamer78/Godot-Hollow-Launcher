using Godot;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;

public partial class Main : Node2D
{
    [Export] public int Coins { get; set; } = 40;
    [Export] public bool DoorOpen { get; set; } = false;
    private int frames;
    private Vector2 initial;
    private bool metadataReentryPassed;
    private bool instanceNamesReady;
    private bool graphics;

    [DllImport("steam_api64", EntryPoint = "SteamAPI_Init", CallingConvention = CallingConvention.Cdecl)]
    [return: MarshalAs(UnmanagedType.I1)]
    private static extern bool SteamInit();

    [DllImport("steam_api", EntryPoint = "SteamAPI_IsSteamRunning", CallingConvention = CallingConvention.Cdecl)]
    [return: MarshalAs(UnmanagedType.I1)]
    private static extern bool SteamIsRunning();

    [DllImport(@"runtimes\win-x64\native\StEaM_API64.DlL", EntryPoint = "SteamAPI_InitFlat", CallingConvention = CallingConvention.Cdecl)]
    private static extern int SteamInitFlat(IntPtr errorMessage);

    [DllImport("steam_api64", EntryPoint = "SteamInternal_SteamAPI_Init", CallingConvention = CallingConvention.Cdecl)]
    private static extern int SteamInitWithInterfaces(IntPtr versions, IntPtr errorMessage);

    [DllImport("steam_api64", EntryPoint = "SteamAPI_RunCallbacks", CallingConvention = CallingConvention.Cdecl)]
    private static extern void SteamRunCallbacks();

    [DllImport("dxgi.dll", EntryPoint = "CreateDXGIFactory1", CallingConvention = CallingConvention.StdCall)]
    private static extern int CreateDxgiFactory(in Guid interfaceId, out IntPtr factory);

    public override void _EnterTree()
    {
        var named = GetNodeOrNull<InstancePropertyProbe>("%NamedInstance");
        var unnamed = GetNodeOrNull<InstancePropertyProbe>("UnnamedInstance");
        instanceNamesReady = named is { ReceivedUniqueNameSetting: true, ReceivedVisibilitySetting: true, Visible: false, Marker: 17 }
            && named.Owner == this && unnamed is { ReceivedUniqueNameSetting: false, Visible: true, Marker: 29 }
            && GetNodeOrNull("%UnnamedInstance") == null;
    }

    public override void _Ready()
    {
        if (!instanceNamesReady) throw new Exception("The serialized scene instance flags were not applied before _EnterTree");
        var label = GetNode<InstancePropertyProbe>("%NamedInstance");
        if (label.LinkedNodes is not { Count: 1 } || label.LinkedNodes[0] != label.GetNode("LinkedChild"))
            throw new Exception("The exported node array did not receive resolved nodes from the game pack");
        using (var effect = new TextEffectProbe())
        {
            label.InstallEffect(effect);
            label.Text = "[hollowproof]ready[/hollowproof]";
            if (!label.BbcodeEnabled || label.GetParsedText() != "ready")
                throw new Exception("The managed custom text effect was not recognized");
        }
        if (!DirAccess.GetFilesAt("res://reentry").Contains("Avatar.tscn"))
            throw new Exception("Managed directory listing missed a file in the mounted game pack");
        var control = GetNode<InstancePropertyProbe>("UnnamedInstance");
        using (var movement = CreateTween())
        {
            var target = new Vector2(30, 10);
            if (movement.TweenProperty(control, "global_position", target, 0.1) == null)
                throw new Exception("A managed control's native position was unavailable to TweenProperty");
            movement.CustomStep(0.2);
            if (control.GlobalPosition != target)
                throw new Exception("TweenProperty did not update the managed control's native position");
            control.Position = Vector2.Zero;
        }
        if (!StartupSettings.Passed) throw new Exception("Typed C# autoload did not initialize before the main scene");
        if (SteamInit() || SteamIsRunning() || SteamInitFlat(IntPtr.Zero) != 2 || SteamInitWithInterfaces(IntPtr.Zero, IntPtr.Zero) != 2)
            throw new Exception("Steam startup calls should report that the client is unavailable");
        SteamRunCallbacks();
        GD.Print("HOLLOW_UNAVAILABLE_STEAM_PASS");
        if (CreateDxgiFactory(Guid.Empty, out var factory) != unchecked((int)0x887A0004) || factory != IntPtr.Zero)
            throw new Exception("The DXGI factory probe should report that DXGI is unavailable");
        using (var animation = new Animation())
        {
            LegacyApiCalls.WriteAnimationLength(animation, 0.75f);
            if (LegacyApiCalls.ReadAnimationLength(animation) != 0.75f || animation.Length != 0.75)
                throw new Exception("Historical C# animation signatures did not resolve");
        }
        GD.Print("HOLLOW_LEGACY_API_PASS");
        // Match desktop games which assume an OpenXR interface always exists,
        // including on a phone without a VR runtime. It must report unavailable.
        var xr = XRServer.FindInterface("OpenXR");
        if (xr.IsInitialized() || xr.Initialize() || xr.GetCapabilities() != 0 || xr.IsPrimary())
            throw new Exception("Unavailable OpenXR interface incorrectly reports VR support");
        if (XRServer.FindInterface("UnregisteredProofInterface") != null)
            throw new Exception("Unknown XR interfaces must still return null");
        GD.Print("HOLLOW_UNAVAILABLE_XR_PASS");
        var discovered = ReentryLoader.Load("res://reentry/Avatar.tscn", "res://reentry/Nested.tscn");
        if (discovered.Count != 2 || ReentryLoader.NestedLoads != 1)
            throw new Exception("Script metadata eagerly initialized the avatar during scene enumeration");
        using (var avatar = discovered[0].Instantiate<ReentryAvatar>())
        {
            if (avatar.RelatedCount() != 1 || ReentryLoader.NestedLoads != 2 || !(bool)avatar.Get("Available")
                || !avatar.HasSignal("ReadyForPlay"))
                throw new Exception("Normal avatar initialization or exported metadata was lost");
        }
        metadataReentryPassed = true;
        GD.Print("HOLLOW_METADATA_REENTRY_PASS");
        initial = new Vector2(3, 4);
        Position = initial;
        AddChild(new Node { Name = "ManagedChild" });
        graphics = DisplayServer.GetName() != "headless";
        if (graphics)
        {
            var textures = new Godot.Collections.Array();
            for (int i = 0; i < 5; i++)
            {
                using var image = Image.CreateEmpty(4, 4, false, Image.Format.Rgba8);
                image.Fill(i == 3 ? Colors.Lime : Colors.Red);
                textures.Add(ImageTexture.CreateFromImage(image));
            }
            var shader = new Shader { Code = """
                shader_type canvas_item;
                render_mode unshaded;
                uniform sampler2D Masks[5] : filter_nearest;
                uniform int selected = 3;
                vec4 pick_mask(inout int slot, vec2 uv) { return texture(Masks[slot++], uv); }
                void fragment() {
                    int slot = selected;
                    COLOR = pick_mask(slot, UV);
                    COLOR.g *= float(slot - selected) * 0.25;
                }
                """ };
            var material = new ShaderMaterial { Shader = shader };
            material.SetShaderParameter("Masks", textures);
            AddChild(new ColorRect { Size = new Vector2(128, 128), Color = Colors.White, Material = material });
            AddChild(new ColorRect { Position = new Vector2(150, 0), Size = new Vector2(128, 128),
                Material = new ShaderMaterial { Shader = new Shader { Code = "shader_type canvas_item; render_mode unshaded; void fragment(){COLOR=vec4(0.0,0.25,0.0,1.0);}" } } });
        }
        GD.Print("HOLLOW_GODOT_DOTNET_READY: original C# scene instantiated");
    }

    public override void _Process(double delta)
    {
        Position += Vector2.Right;
        if (++frames != 8) return;
        var values = new Dictionary<string, int> { ["coins"] = Coins, ["bonus"] = 2 };
        Coins = values.Values.Sum(); DoorOpen = Coins == 42;
        bool passed = metadataReentryPassed && instanceNamesReady && DoorOpen && Position.X == initial.X + 8 && GetNode("ManagedChild") != null
            && (int)Get("Coins") == 42 && (bool)Get("DoorOpen");
        string bclPath = System.IO.Path.Combine(ProjectSettings.GlobalizePath("user://"), "bcl-proof.txt");
        System.IO.File.WriteAllText(bclPath, "Hollow managed IO");
        passed &= System.IO.File.ReadAllText(bclPath) == "Hollow managed IO";
        if (graphics)
        {
            using var image = GetViewport().GetTexture().GetImage();
            var pixel = image.GetPixel(32, 32);
            var expected = image.GetPixel(182, 32);
            // Green proves sampler #3 was used; 0.25 proves slot++ ran once.
            passed &= pixel.R < 0.02f && pixel.G > 0.1f && Math.Abs(pixel.G - expected.G) < 0.02f && pixel.B < 0.02f && pixel.A > 0.98f;
            GD.Print("HOLLOW_SAMPLER_PIXEL: " + pixel);
            GD.Print(passed ? "HOLLOW_SAMPLER_ARRAY_RENDER_PASS" : "HOLLOW_SAMPLER_ARRAY_RENDER_FAIL");
            image.SavePng("user://sampler-proof.png");
        }
        using var file = Godot.FileAccess.Open("user://dotnet-proof.json", Godot.FileAccess.ModeFlags.Write);
        if (file == null) throw new Exception("Godot save API did not open the proof record");
        file.StoreString("{\"passed\":" + (passed ? "true" : "false") + ",\"frames\":" + frames
            + ",\"coins\":" + Coins + ",\"godot_game_execution\":true,\"bcl_file_io\":true,\"metadata_reentry\":"
            + (metadataReentryPassed ? "true" : "false") + ",\"unavailable_xr\":true,\"legacy_api\":true,\"sampler_array_rendering\":" + (graphics ? "true" : "false") + "}");
        file.Close();
        GD.Print(passed ? "HOLLOW_GODOT_DOTNET_PASS" : "HOLLOW_GODOT_DOTNET_FAIL");
        GetTree().Quit(passed ? 0 : 1);
    }
}
