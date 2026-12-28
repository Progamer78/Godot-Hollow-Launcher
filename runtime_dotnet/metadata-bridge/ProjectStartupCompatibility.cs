using System.Reflection;
using System.Reflection.Emit;

namespace Hollow.MetadataBridge;

public static class ProjectStartupCompatibility
{
    private const string Models = "MegaCrit.Sts2.Core.Models.";

    public static void Prepare(Assembly project)
    {
        if (project.GetName().Name != "sts2" || project.GetType(Models + "ModelDb") is not Type modelDb) return;

        try
        {
            var catalog = project.GetType(Models + "AbstractModelSubtypes");
            var entries = catalog?.GetField("_subtypes", BindingFlags.NonPublic | BindingFlags.Static);
            if (entries?.FieldType != typeof(Type[]) || entries.GetValue(null) is not Type[] types) return;

            // Mono can run beforefieldinit constructors during Activator.CreateInstance.
            // Let the game's normal catalog create each canonical model once, after
            // any models its static constructor looks up in ModelDb.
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
                        method.DeclaringType != modelDb || !method.IsGenericMethod) continue;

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
        catch (Exception error) when (error is ArgumentException or FileNotFoundException or FileLoadException
            or NotSupportedException or TypeLoadException or BadImageFormatException or TypeInitializationException)
        {
            Console.WriteLine("HOLLOW_DOTNET: could not inspect game model startup dependencies: " + error.Message);
        }
    }
}
