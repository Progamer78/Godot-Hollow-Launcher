using Godot;

public partial class InstancePropertyProbe : Node
{
    [Export] public int Marker { get; set; }
    public bool ReceivedUniqueNameSetting { get; private set; }

    public override bool _Set(StringName property, Variant value)
    {
        if (property != Node.PropertyName.UniqueNameInOwner) return false;

        // Simulate the property dispatch claiming the setting without applying it.
        ReceivedUniqueNameSetting = true;
        return true;
    }
}
