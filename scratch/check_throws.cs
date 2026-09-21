using System;
using System.IO;
using System.Reflection.Metadata;
using System.Reflection.Metadata.Ecma335;
using System.Reflection.PortableExecutable;

using var stream = File.OpenRead(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
using var peReader = new PEReader(stream);
var mr = peReader.GetMetadataReader();

// Let's search all methods for throw (0x7A) instructions, and check what's right before them in RSZFile
foreach (var handle in mr.MethodDefinitions)
{
    var m = mr.GetMethodDefinition(handle);
    if (m.RelativeVirtualAddress == 0) continue;
    var type = mr.GetTypeDefinition(m.GetDeclaringType());
    string tName = mr.GetString(type.Name);
    string mName = mr.GetString(m.Name);
    if (tName == "RSZFile" && mName.Contains("InstanceUnflatten"))
    {
        Console.WriteLine($"RSZFile.{mName} RVA: {m.RelativeVirtualAddress:X}");
        var body = peReader.GetMethodBody(m.RelativeVirtualAddress);
        var il = body.GetILBytes();
        for (int i = 0; i < il.Length; i++)
        {
            if (il[i] == 0x7A) // throw
            {
                Console.WriteLine($"  Throw at {i:X4}");
            }
        }
    }
}
