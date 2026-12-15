using System;
using System.IO;
using System.Linq;
using System.Reflection;

var appDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentEditor.App.dll");
var cfgType = appDll.GetType("ContentEditor.AppConfig");
foreach (var p in cfgType.GetProperties())
{
    if (p.Name.Contains("Rsz") || p.Name.Contains("Path") || p.Name.Contains("Json"))
    {
        Console.WriteLine($"  {p.PropertyType.Name} {p.Name}");
    }
}
// Also check nested types or GameConfig in App
var gameCfgType = appDll.GetType("ContentEditor.AppConfig+AppGameConfig");
Console.WriteLine("AppGameConfig properties:");
foreach (var f in gameCfgType.GetFields(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance))
{
    Console.WriteLine($"  {f.FieldType.Name} {f.Name}");
}
