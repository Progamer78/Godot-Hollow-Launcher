using Mono.Cecil;
using Mono.Cecil.Cil;

// Godot 4.5.1 exposed AnimationPlayer.CurrentAnimation as string; 4.6/4.7
// changed the property type to StringName. Keep older compiled C# assemblies
// running by adding forwarding overloads on the trusted GodotSharp API.
internal static class AnimationPlayerCompatibility
{
    public static int Add(ModuleDefinition module)
    {
        var player = module.GetType("Godot.AnimationPlayer");
        var stringName = module.GetType("Godot.StringName");
        if (player == null || stringName == null) return 0;
        int added = 0;

        bool hasStringGetter = player.Methods.Any(m =>
            m.Name == "get_CurrentAnimation" && !m.IsStatic && m.Parameters.Count == 0 &&
            m.ReturnType.FullName == "System.String");
        var targetGet = player.Methods.FirstOrDefault(m =>
            m.Name == "get_CurrentAnimation" && !m.IsStatic && m.Parameters.Count == 0 &&
            m.ReturnType.FullName == "Godot.StringName");
        var toStringOp = stringName.Methods.FirstOrDefault(m =>
            m.Name == "op_Implicit" && m.IsStatic && m.Parameters.Count == 1 &&
            m.Parameters[0].ParameterType.FullName == "Godot.StringName" &&
            m.ReturnType.FullName == "System.String");
        if (!hasStringGetter && targetGet != null && toStringOp != null)
        {
            var getter = new MethodDefinition(
                "get_CurrentAnimation",
                MethodAttributes.Public | MethodAttributes.HideBySig | MethodAttributes.SpecialName,
                module.TypeSystem.String);
            var il = getter.Body.GetILProcessor();
            il.Append(Instruction.Create(OpCodes.Ldarg_0));
            il.Append(Instruction.Create(targetGet.IsVirtual ? OpCodes.Callvirt : OpCodes.Call, targetGet));
            il.Append(Instruction.Create(OpCodes.Call, toStringOp));
            il.Append(Instruction.Create(OpCodes.Ret));
            player.Methods.Add(getter);
            added++;
        }

        bool hasStringSetter = player.Methods.Any(m =>
            m.Name == "set_CurrentAnimation" && !m.IsStatic && m.Parameters.Count == 1 &&
            m.Parameters[0].ParameterType.FullName == "System.String" &&
            m.ReturnType.FullName == "System.Void");
        var targetSet = player.Methods.FirstOrDefault(m =>
            m.Name == "SetCurrentAnimation" && !m.IsStatic && m.Parameters.Count == 1 &&
            m.Parameters[0].ParameterType.FullName == "System.String" &&
            m.ReturnType.FullName == "System.Void");
        if (!hasStringSetter && targetSet != null)
        {
            var setter = new MethodDefinition(
                "set_CurrentAnimation",
                MethodAttributes.Public | MethodAttributes.HideBySig | MethodAttributes.SpecialName,
                module.TypeSystem.Void);
            setter.Parameters.Add(new ParameterDefinition("value", ParameterAttributes.None, module.TypeSystem.String));
            var il = setter.Body.GetILProcessor();
            il.Append(Instruction.Create(OpCodes.Ldarg_0));
            il.Append(Instruction.Create(OpCodes.Ldarg_1));
            il.Append(Instruction.Create(targetSet.IsVirtual ? OpCodes.Callvirt : OpCodes.Call, targetSet));
            il.Append(Instruction.Create(OpCodes.Ret));
            player.Methods.Add(setter);
            added++;
        }

        return added;
    }
}
