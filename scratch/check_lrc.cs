using System;
using System.IO;
using System.Linq;
using System.Reflection;

var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
var lrcType = reeLibDll.GetType("ReeLib.LocalResourceCache");
Console.WriteLine("LocalResourceCache methods:");
foreach (var m in lrcType.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.Static))
{
    Console.WriteLine($"  {m.ReturnType.Name} {m.Name}({string.Join(", ", m.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name))})");
}
Console.WriteLine("LocalResourceCache ctors:");
foreach (var c in lrcType.GetConstructors(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance))
{
    Console.WriteLine($"  ctor({string.Join(", ", c.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name))})");
}
