using Godot;

public partial class InstancePropertyProbe : RichTextLabel
{
    [Export] public int Marker { get; set; }
    [Export] public Godot.Collections.Array<Node> LinkedNodes { get; set; } = null!;
    public bool ReceivedUniqueNameSetting { get; private set; }
    public bool ReceivedVisibilitySetting { get; private set; }

    public override bool _Set(StringName property, Variant value)
    {
        // Simulate the property dispatch claiming the setting without applying it.
        if (property == Node.PropertyName.UniqueNameInOwner)
        {
            ReceivedUniqueNameSetting = true;
            return true;
        }
        if (property == CanvasItem.PropertyName.Visible)
        {
            ReceivedVisibilitySetting = true;
            return true;
        }
        return property == RichTextLabel.PropertyName.BbcodeEnabled;
    }
}
