using System;
using System.IO;
using System.Linq;
using System.Reflection;

var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
var cfgType = reeLibDll.GetType("ReeLib.GameConfig");

Console.WriteLine("GameConfig properties:");
foreach (var p in cfgType.GetProperties())
{
    Console.WriteLine($"  {p.PropertyType.Name} {p.Name}");
}
