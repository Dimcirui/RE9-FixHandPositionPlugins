using System;
using System.IO;
using System.Linq;
using System.Reflection;

var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
var wsType = reeLibDll.GetType("ReeLib.Workspace");

var prop = wsType.GetProperty("RszFileOption");
Console.WriteLine("RszFileOption property: " + (prop != null ? prop.ToString() : "null"));

foreach (var m in wsType.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance))
{
    if (m.Name.Contains("Rsz") || m.Name.Contains("Option"))
    {
        Console.WriteLine($"  Method: {m.Name}");
    }
}
