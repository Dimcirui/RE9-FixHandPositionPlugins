using System;
using System.IO;
using System.Reflection;

var reeLibDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
var appDll = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentEditor.App.dll");

// Check how Workspace initializes RSZ Parser
var wsType = reeLibDll.GetType("ReeLib.Workspace");
var gameNameType = reeLibDll.GetType("ReeLib.GameName");
object re4 = Enum.Parse(gameNameType, "re4");

// Check Workspace constructors
foreach (var ctor in wsType.GetConstructors())
{
    Console.WriteLine("Workspace ctor: " + string.Join(", ", ctor.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name)));
}
