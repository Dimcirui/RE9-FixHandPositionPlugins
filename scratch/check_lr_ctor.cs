using System;
using System.IO;
using System.Linq;
using System.Reflection;

var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
var localResType = reeLibDll.GetType("ReeLib.LocalResources");
Console.WriteLine("LocalResources ctors:");
foreach (var c in localResType.GetConstructors(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance))
{
    Console.WriteLine("  " + string.Join(", ", c.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name)));
}
