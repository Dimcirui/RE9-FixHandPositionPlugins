using System;
using System.IO;
using System.Reflection;

try
{
    var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
    
    // Find PfbFile or RSZ loader
    foreach (var t in reeLibDll.GetTypes())
    {
        if (t.Name.Contains("Pfb") || t.Name.Contains("Prefab"))
        {
            Console.WriteLine($"Type: {t.FullName}");
            foreach (var ctor in t.GetConstructors())
            {
                Console.WriteLine($"  ctor({string.Join(", ", ctor.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name))})");
            }
        }
    }
}
catch (Exception ex)
{
    Console.WriteLine("Error: " + ex);
}
