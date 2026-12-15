using System;
using System.IO;
using System.Reflection;

try
{
    var appDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentEditor.App.dll");
    var patcherDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentPatcher.dll");
    var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");

    var wmType = appDll.GetType("ContentEditor.App.WorkspaceManager");
    var gameIdentType = reeLibDll.GetType("ReeLib.GameIdentifier");
    object gameIdent = Activator.CreateInstance(gameIdentType, new object[] { "re4" });

    var appCfgType = appDll.GetType("ContentEditor.AppConfig");
    var loadCfgMethod = appCfgType.GetMethod("LoadConfigs", BindingFlags.Public | BindingFlags.Static);
    loadCfgMethod.Invoke(null, null);

    Console.WriteLine("--- TEST 1: Current configuration (with rszre4.json) ---");
    var getWsMethod = wmType.GetMethod("GetWorkspace", new[] { gameIdentType });
    object ws1 = getWsMethod.Invoke(null, new object[] { gameIdent });
    
    var wsType = ws1.GetType();
    var rmProp = wsType.GetProperty("ResourceManager");
    object rm1 = rmProp.GetValue(ws1);

    var fhType = patcherDll.GetType("ContentPatcher.FileHandle");
    var tryLoadMethod = rm1.GetType().GetMethod("TryGetOrLoadFile", new[] { typeof(string), fhType.MakeByRefType() });
    string pfbPath = @"D:\r\re_chunk_000\natives\stm\_chainsaw\appsystem\character\ch0a0z0\costume\cha002_01.pfb.17";
    
    object[] callArgs1 = new object[] { pfbPath, null };
    bool res1 = (bool)tryLoadMethod.Invoke(rm1, callArgs1);
    Console.WriteLine("Test 1 Result: " + res1);
    if (!res1)
    {
        var getErrMethod = rm1.GetType().GetMethod("GetLastFileImportError");
        Console.WriteLine("Test 1 Error: " + getErrMethod.Invoke(rm1, new object[] { pfbPath }));
    }

    // 2. Now test after clearing rsz_json_path!
    Console.WriteLine("\n--- TEST 2: Clear rsz_json_path and reload ---");
    var getGameCfgMethod = appCfgType.GetMethod("GetGameConfig", BindingFlags.Public | BindingFlags.Static, new[] { gameIdentType });
    object gameCfg = getGameCfgMethod.Invoke(null, new object[] { gameIdent });
    var rszJsonField = gameCfg.GetType().GetField("rszJson");
    Console.WriteLine("Old rszJson: " + rszJsonField.GetValue(gameCfg));
    rszJsonField.SetValue(gameCfg, "");

    // Release old workspace
    var releaseMethod = wmType.GetMethod("Release", BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static);
    releaseMethod.Invoke(null, new object[] { ws1.GetType().GetProperty("Env").GetValue(ws1) });

    // Get fresh workspace
    object ws2 = getWsMethod.Invoke(null, new object[] { gameIdent });
    object rm2 = rmProp.GetValue(ws2);
    object[] callArgs2 = new object[] { pfbPath, null };
    bool res2 = (bool)tryLoadMethod.Invoke(rm2, callArgs2);
    Console.WriteLine("Test 2 Result: " + res2);
    if (!res2)
    {
        var getErrMethod = rm2.GetType().GetMethod("GetLastFileImportError");
        Console.WriteLine("Test 2 Error: " + getErrMethod.Invoke(rm2, new object[] { pfbPath }));
    }
    else
    {
        Console.WriteLine("SUCCESS! The file loaded perfectly when rsz_json_path is empty!");
    }
}
catch (Exception ex)
{
    Console.WriteLine("Exception: " + ex);
    if (ex.InnerException != null) Console.WriteLine("Inner: " + ex.InnerException);
}
