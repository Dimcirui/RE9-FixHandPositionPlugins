using System;
using System.IO;
using System.Reflection;

try
{
    var patcherDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentPatcher.dll");
    var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
    
    // Check if ContentWorkspace can be instantiated or if there are helpers
    var wsType = patcherDll.GetType("ContentPatcher.ContentWorkspace");
    Console.WriteLine("Constructors for ContentWorkspace:");
    foreach (var ctor in wsType.GetConstructors())
    {
        Console.WriteLine($"  .ctor({string.Join(", ", ctor.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name))})");
    }
}
catch (Exception ex)
{
    Console.WriteLine("Error: " + ex);
}
