using System;
using System.IO;
using System.Linq;
using System.Reflection;

var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
var metaType = reeLibDll.GetType("ReeLib.ResourceMetadata");
Console.WriteLine("ResourceMetadata properties:");
foreach (var p in metaType.GetProperties())
{
    Console.WriteLine($"  {p.PropertyType.Name} {p.Name}");
}
