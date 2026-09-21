using System;
using System.IO;
using System.Reflection;

var patcherDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentPatcher.dll");
var pfbLoaderType = patcherDll.GetType("ContentPatcher.PfbFileLoader");
Console.WriteLine("PfbFileLoader methods:");
foreach (var m in pfbLoaderType.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.Static))
{
    Console.WriteLine($"  {m.ReturnType.Name} {m.Name}({string.Join(", ", m.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name))})");
}
