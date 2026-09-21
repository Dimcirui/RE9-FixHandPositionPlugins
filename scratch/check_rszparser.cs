using System;
using System.IO;
using System.Linq;
using System.Reflection;

var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
var rszParserType = reeLibDll.GetType("ReeLib.RszParser");
Console.WriteLine("RszParser constructors:");
foreach (var c in rszParserType.GetConstructors())
{
    Console.WriteLine($"  ctor({string.Join(", ", c.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name))})");
}

Console.WriteLine("RszParser methods:");
foreach (var m in rszParserType.GetMethods(BindingFlags.Public | BindingFlags.Static))
{
    Console.WriteLine($"  static {m.Name}({string.Join(", ", m.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name))})");
}
