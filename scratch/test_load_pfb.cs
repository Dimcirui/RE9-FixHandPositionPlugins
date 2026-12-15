using System;
using System.IO;
using System.Reflection;

try
{
    var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
    var parserType = reeLibDll.GetType("ReeLib.RszParser");
    var optType = reeLibDll.GetType("ReeLib.RszFileOption");
    var gameNameType = reeLibDll.GetType("ReeLib.GameName");
    var pfbFileType = reeLibDll.GetType("ReeLib.PfbFile");
    var fileHandlerType = reeLibDll.GetType("ReeLib.FileHandler");

    string jsonPath = @"F:\MakeMod\RE_RSZ-main(2023.10.10)\RE_RSZ-main\rszre4.json";
    Console.WriteLine("Loading RszParser from: " + jsonPath);
    var getInstanceMethod = parserType.GetMethod("GetInstance", new[] { typeof(string) });
    var parser = getInstanceMethod.Invoke(null, new object[] { jsonPath });
    Console.WriteLine("Parser loaded: " + (parser != null));

    object re4Enum = Enum.Parse(gameNameType, "re4");
    var opt = Activator.CreateInstance(optType, new object[] { re4Enum, parser });
    Console.WriteLine("Option created: " + (opt != null));

    string pfbPath = @"D:\r\re_chunk_000\natives\stm\_chainsaw\appsystem\character\ch0a0z0\costume\cha002_01.pfb.17";
    Console.WriteLine("File exists: " + File.Exists(pfbPath));
    if (File.Exists(pfbPath))
    {
        Console.WriteLine("File length: " + new FileInfo(pfbPath).Length);
        using var stream = File.OpenRead(pfbPath);
        var fh = Activator.CreateInstance(fileHandlerType, new object[] { stream, pfbPath });
        var pfb = Activator.CreateInstance(pfbFileType, new object[] { opt, fh });
        Console.WriteLine("PfbFile instance created.");
        var readMethod = pfbFileType.GetMethod("Read", Type.EmptyTypes);
        readMethod.Invoke(pfb, null);
        Console.WriteLine("PfbFile Read SUCCESSFUL!");
    }
}
catch (Exception ex)
{
    Console.WriteLine("EXCEPTION: " + ex);
    if (ex.InnerException != null)
    {
        Console.WriteLine("INNER EXCEPTION: " + ex.InnerException);
    }
}
