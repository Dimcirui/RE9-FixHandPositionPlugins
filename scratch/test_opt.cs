using System;
using System.IO;
using System.Linq;
using System.Reflection;

var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
var optType = reeLibDll.GetType("ReeLib.RszFileOption");
Console.WriteLine("RszFileOption properties:");
foreach (var p in optType.GetProperties())
{
    Console.WriteLine($"  {p.PropertyType.Name} {p.Name}");
}
Console.WriteLine("RszFileOption constructors:");
foreach (var c in optType.GetConstructors())
{
    Console.WriteLine($"  ctor({string.Join(", ", c.GetParameters().Select(param => param.ParameterType.Name + " " + param.Name))})");
}
