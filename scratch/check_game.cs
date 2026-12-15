using System;
using System.IO;
using System.Reflection;

try
{
    var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
    
    // Check GameName enum values
    var gameNameType = reeLibDll.GetType("ReeLib.GameName");
    Console.WriteLine("GameName values:");
    foreach (var val in Enum.GetNames(gameNameType))
    {
        Console.WriteLine($"  {val}");
    }
}
catch (Exception ex)
{
    Console.WriteLine("Error: " + ex);
}
