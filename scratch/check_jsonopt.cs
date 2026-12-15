using System;
using System.IO;
using System.Reflection;
using System.Text.Json;
using System.Text.Json.Serialization.Metadata;

try
{
    var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
    var wsType = reeLibDll.GetType("ReeLib.Workspace");
    var m = wsType.GetMethod("CreateJsonSerializerOptions", BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static);
    if (m != null)
    {
        var opts = (JsonSerializerOptions)m.Invoke(null, null);
        Console.WriteLine("Got JsonSerializerOptions from Workspace, TypeInfoResolver: " + (opts.TypeInfoResolver != null));
    }
}
catch (Exception ex)
{
    Console.WriteLine("Error: " + ex);
}
