using System;
using System.IO;
using System.Reflection;

try
{
    var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
    var patcherDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentPatcher.dll");
    var appDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentEditor.App.dll");

    var gameNameType = reeLibDll.GetType("ReeLib.GameName");
    var wsType = reeLibDll.GetType("ReeLib.Workspace");
    var gameCfgType = reeLibDll.GetType("ReeLib.GameConfig");
    var gameIdentType = reeLibDll.GetType("ReeLib.GameIdentifier");
    var localResType = reeLibDll.GetType("ReeLib.LocalResources");
    var pfbFileType = reeLibDll.GetType("ReeLib.PfbFile");
    var fileHandlerType = reeLibDll.GetType("ReeLib.FileHandler");

    // Create GameConfig for re4 without rsz_json_path (using default resources)
    string resPath = @"C:\Users\Motoka\AppData\Roaming\REE-Lib\resources";
    object gameIdent = Activator.CreateInstance(gameIdentType, new object[] { "re4" });
    object localRes = Activator.CreateInstance(localResType, new object[] { resPath, gameIdent });

    object gameCfg = Activator.CreateInstance(gameCfgType, new object[] { gameIdent, localRes });
    var gamePathProp = gameCfgType.GetProperty("GamePath");
    gamePathProp.SetValue(gameCfg, @"E:\Program Files (x86)\Steam\steamapps\common\RESIDENT EVIL 4  BIOHAZARD RE4");

    Console.WriteLine("Creating Workspace with default REE-Lib resources...");
    object ws = Activator.CreateInstance(wsType, new object[] { gameCfg });
    
    // Check RszFileOption
    var rszOptProp = wsType.GetProperty("RszFileOption");
    object rszOpt = rszOptProp.GetValue(ws);
    Console.WriteLine("RszFileOption: " + (rszOpt != null ? "Loaded successfully" : "NULL"));

    string pfbPath = @"D:\r\re_chunk_000\natives\stm\_chainsaw\appsystem\character\ch0a0z0\costume\cha002_01.pfb.17";
    Console.WriteLine("Testing read of: " + pfbPath);
    using var stream = File.OpenRead(pfbPath);
    var fh = Activator.CreateInstance(fileHandlerType, new object[] { stream, pfbPath });
    var pfb = Activator.CreateInstance(pfbFileType, new object[] { rszOpt, fh });

    var readMethod = pfbFileType.GetMethod("Read", Type.EmptyTypes);
    readMethod.Invoke(pfb, null);
    Console.WriteLine("SUCCESS! PfbFile read cha002_01.pfb.17 without any errors!");

    var setupGoMethod = pfbFileType.GetMethod("SetupGameObjects", Type.EmptyTypes);
    if (setupGoMethod != null)
    {
        setupGoMethod.Invoke(pfb, null);
        Console.WriteLine("SUCCESS! SetupGameObjects completed without any errors!");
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
