using System;
using System.IO;
using System.Linq;
using System.Reflection;

var patcherDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentPatcher.dll");
var appDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentEditor.App.dll");
var coreDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentEditor.Core.dll");

foreach (var a in new[] { patcherDll, appDll, coreDll })
{
    foreach (var t in a.GetTypes())
    {
        if (t.Name.EndsWith("Loader") || t.GetInterfaces().Any(i => i.Name.Contains("Loader") || i.Name.Contains("IFileHandler")))
        {
            Console.WriteLine($"{a.GetName().Name}: {t.FullName}");
        }
    }
}
