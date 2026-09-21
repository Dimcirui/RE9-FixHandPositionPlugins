using System;
using System.IO;
using System.Reflection.Metadata;
using System.Reflection.Metadata.Ecma335;
using System.Reflection.PortableExecutable;

using var stream = File.OpenRead(@"F:\MakeMod\ContentEditor-win64\ContentEditor.App.dll");
using var peReader = new PEReader(stream);
var mr = peReader.GetMetadataReader();

foreach (var handle in mr.MethodDefinitions)
{
    var m = mr.GetMethodDefinition(handle);
    if (m.RelativeVirtualAddress == 0) continue;
    string mName = mr.GetString(m.Name);
    var type = mr.GetTypeDefinition(m.GetDeclaringType());
    string tName = mr.GetString(type.Name);
    if (tName == "WorkspaceManager" && mName == "InitWorkspaceConfig")
    {
        var body = peReader.GetMethodBody(m.RelativeVirtualAddress);
        var il = body.GetILBytes();
        // dump all instructions from 0x0020 to 0x0070
        for (int i = 0x20; i < 0x60; i++)
        {
            Console.WriteLine($"{i:X4}: {il[i]:X2}");
        }
    }
}
