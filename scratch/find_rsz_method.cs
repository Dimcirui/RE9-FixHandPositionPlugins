using System;
using System.IO;
using System.Linq;
using System.Reflection;

var appDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentEditor.App.dll");
foreach (var t in appDll.GetTypes())
{
    foreach (var m in t.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static | BindingFlags.Instance))
    {
        if (m.Name.Contains("GetGameRszJsonPath"))
        {
            Console.WriteLine($"Method: {t.FullName}.{m.Name}");
        }
    }
}
