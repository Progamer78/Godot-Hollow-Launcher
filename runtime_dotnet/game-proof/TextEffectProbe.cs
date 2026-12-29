using Godot;

public partial class TextEffectProbe : RichTextEffect
{
    public string bbcode => "hollowproof";

    public override bool _ProcessCustomFX(CharFXTransform character) => true;
}
