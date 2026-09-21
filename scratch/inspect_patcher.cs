using System;
using System.IO;
using System.Linq;
using System.Reflection;

var patcherDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentPatcher.dll");
var wsType = patcherDll.GetType("ContentPatcher.ContentWorkspace");
var prop = wsType.GetProperty("ResourceManager");
Console.WriteLine("Property Type: " + prop.PropertyType.FullName);
var rmType = prop.PropertyType;
foreach (var m in rmType.GetMethods(BindingFlags.Public | BindingFlags.Instance))
{
    if (m.Name.Contains("TryGet") || m.Name.Contains("LoadFile") || m.Name.Contains("CanLoad") || m.Name.Contains("Error"))
    {
        Console.WriteLine($"  {m.ReturnType.Name} {m.Name}({string.Join(", ", m.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name))})");
    }
}
