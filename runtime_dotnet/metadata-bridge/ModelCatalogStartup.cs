using System.Reflection;
using System.Reflection.Emit;

namespace Hollow.MetadataBridge;

internal static class ModelCatalogStartup
{
    internal static void OrderByDependencies(Type lookupType, Type[] types)
    {
        // Mono can run beforefieldinit constructors during Activator.CreateInstance.
        // Register each model after the models its static constructor looks up.
        var catalogTypes = new HashSet<Type>(types);
        var dependencies = new Dictionary<Type, HashSet<Type>>();
        foreach (Type type in types)
        {
            if (type.TypeInitializer is not ConstructorInfo initializer ||
                initializer.GetMethodBody()?.GetILAsByteArray() is not byte[] body) continue;

            foreach (var instruction in MetadataFactoryInvoker.ReadInstructions(body))
            {
                if (instruction.Code != OpCodes.Call || instruction.Operand is not int token ||
                    initializer.Module.ResolveMethod(token) is not MethodInfo method ||
                    method.DeclaringType != lookupType || !method.IsGenericMethod) continue;

                foreach (Type dependency in method.GetGenericArguments())
                {
                    if (!catalogTypes.Contains(dependency) || dependency == type) continue;
                    if (!dependencies.TryGetValue(type, out var required))
                        dependencies[type] = required = new HashSet<Type>();
                    required.Add(dependency);
                }
            }
        }

        if (dependencies.Count == 0) return;
        var ordered = new List<Type>(types.Length);
        var registered = new HashSet<Type>();
        var pending = new List<Type>();
        foreach (Type type in types)
        {
            if (!Schedule(type))
            {
                pending.Add(type);
                continue;
            }
            while (pending.RemoveAll(Schedule) > 0) { }
        }

        if (pending.Count != 0)
        {
            Console.WriteLine("HOLLOW_DOTNET: the game model catalog has cyclic startup dependencies.");
            return;
        }
        if (ordered.SequenceEqual(types)) return;
        ordered.CopyTo(types);
        Console.WriteLine("HOLLOW_DOTNET: scheduled game models after their startup dependencies.");

        bool Schedule(Type type)
        {
            if (dependencies.TryGetValue(type, out var required) && !required.IsSubsetOf(registered)) return false;
            ordered.Add(type);
            registered.Add(type);
            return true;
        }
    }
}
