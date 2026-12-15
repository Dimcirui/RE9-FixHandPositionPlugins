using System;
using System.IO;
using System.Linq;
using System.Reflection;

var coreDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentEditor.Core.dll");
var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
var appDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentEditor.App.dll");

Console.WriteLine("Assemblies loaded successfully.");

// Find ResourceManager type
var rmType = coreDll.GetTypes().FirstOrDefault(t => t.Name == "ResourceManager")
          ?? reeLibDll.GetTypes().FirstOrDefault(t => t.Name == "ResourceManager")
          ?? appDll.GetTypes().FirstOrDefault(t => t.Name == "ResourceManager");

if (rmType != null)
{
    Console.WriteLine($"Found ResourceManager in: {rmType.Assembly.GetName().Name}, FullName: {rmType.FullName}");
    foreach (var m in rmType.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.Static))
    {
        if (m.Name.Contains("TryGetOrLoad") || m.Name.Contains("LoadFile") || m.Name.Contains("GetLastFileImportError") || m.Name.Contains("CanLoad"))
        {
            Console.WriteLine($"  {m.ReturnType.Name} {m.Name}({string.Join(", ", m.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name))})");
        }
    }
}
else
{
    Console.WriteLine("ResourceManager type not found directly, listing matching types:");
    foreach (var a in new[] { coreDll, reeLibDll, appDll })
    {
        foreach (var t in a.GetTypes().Where(t => t.Name.Contains("ResourceManager") || t.Name.Contains("Resource")))
        {
            Console.WriteLine($"  {a.GetName().Name}: {t.FullName}");
        }
    }
}
