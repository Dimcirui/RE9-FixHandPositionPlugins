using System;
using System.IO;
using System.Linq;
using System.Reflection;

var appDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentEditor.App.dll");
var cfgType = appDll.GetType("ContentEditor.AppConfig");
foreach (var m in cfgType.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static))
{
    Console.WriteLine($"static {m.ReturnType.Name} {m.Name}({string.Join(", ", m.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name))})");
}
foreach (var p in cfgType.GetProperties(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static))
{
    Console.WriteLine($"static prop {p.PropertyType.Name} {p.Name}");
}
