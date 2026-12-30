using System.Reflection;

namespace Hollow.MetadataBridge;

internal static class SlayTheSpire2Startup
{
    private const string Models = "MegaCrit.Sts2.Core.Models.";

    internal static (Type Lookup, Type[] Entries)? FindCatalog(Assembly project)
    {
        if (project.GetName().Name != "sts2" || project.GetType(Models + "ModelDb") is not Type lookup) return null;

        var catalog = project.GetType(Models + "AbstractModelSubtypes");
        var entries = catalog?.GetField("_subtypes", BindingFlags.NonPublic | BindingFlags.Static);
        return entries?.FieldType == typeof(Type[]) && entries.GetValue(null) is Type[] types
            ? (lookup, types)
            : null;
    }
}
