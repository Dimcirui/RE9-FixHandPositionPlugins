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
    int fileOffset = m.RelativeVirtualAddress - 0x2000 + 0x200;
    var body = peReader.GetMethodBody(m.RelativeVirtualAddress);
    if (fileOffset <= 0x3b8b && 0x3b8b < fileOffset + body.GetILBytes().Length + 12)
    {
        var type = mr.GetTypeDefinition(m.GetDeclaringType());
        Console.WriteLine($"0x3b8b is in: {mr.GetString(type.Name)}.{mr.GetString(m.Name)}");
    }
    if (fileOffset <= 0x54d2 && 0x54d2 < fileOffset + body.GetILBytes().Length + 12)
    {
        var type = mr.GetTypeDefinition(m.GetDeclaringType());
        Console.WriteLine($"0x54d2 is in: {mr.GetString(type.Name)}.{mr.GetString(m.Name)}");
    }
}
