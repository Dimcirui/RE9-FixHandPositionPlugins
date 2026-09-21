using System;
using System.IO;
using System.Linq;
using System.Reflection;

var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
foreach (var t in reeLibDll.GetTypes().Where(t => t.Name.Contains("LocalPaths") || t.Name.Contains("LocalResource") || t.Name.Contains("DatedResourcePath")))
{
    Console.WriteLine($"Type: {t.FullName}");
    foreach (var p in t.GetProperties())
    {
        Console.WriteLine($"  {p.PropertyType.Name} {p.Name}");
    }
}
