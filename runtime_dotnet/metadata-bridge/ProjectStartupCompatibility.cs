using System.Reflection;

namespace Hollow.MetadataBridge;

public static class ProjectStartupCompatibility
{
    public static void Prepare(Assembly project)
    {
        try
        {
            if (SlayTheSpire2Startup.FindCatalog(project) is { } catalog)
                ModelCatalogStartup.OrderByDependencies(catalog.Lookup, catalog.Entries);
        }
        catch (Exception error) when (error is ArgumentException or FileNotFoundException or FileLoadException
            or NotSupportedException or TypeLoadException or BadImageFormatException or TypeInitializationException)
        {
            Console.WriteLine("HOLLOW_DOTNET: could not inspect game model startup dependencies: " + error.Message);
        }
    }
}
