using System;
using System.IO;
using System.Reflection;
using System.Linq;

namespace DnDump
{
    class Program
    {
        static void Main()
        {
            Environment.SetEnvironmentVariable("PATH", @"F:\MakeMod\ContentEditor-win64;" + Environment.GetEnvironmentVariable("PATH"));
            Directory.SetCurrentDirectory(@"F:\MakeMod\ContentEditor-win64");
            
            var asm = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\ContentEditor.App.dll");
            var reeLib = Assembly.LoadFrom(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
            var resType = asm.GetType("ContentEditor.App.FileLoaders.CommonMeshResource");
            
            // Try loading Dummy.fbx as CommonMeshResource
            // Or see how CommonMeshResource is instantiated
            foreach (var ctor in resType.GetConstructors(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance))
            {
                Console.WriteLine($"Ctor: {string.Join(", ", ctor.GetParameters().Select(p => p.ParameterType.Name + " " + p.Name))}");
            }
        }
    }
}
