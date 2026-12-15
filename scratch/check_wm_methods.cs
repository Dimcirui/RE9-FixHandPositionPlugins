using System;
using System.IO;
using System.Reflection;

var appDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentEditor.App.dll");
var wmType = appDll.GetType("ContentEditor.App.WorkspaceManager");
Console.WriteLine("Type: " + wmType.FullName);
foreach (var m in wmType.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static | BindingFlags.Instance))
{
    Console.WriteLine($"  {m.ReturnType.Name} {m.Name}({string.Join(", ", m.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name))})");
}
