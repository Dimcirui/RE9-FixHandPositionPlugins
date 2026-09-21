using System;
using System.IO;
using System.Reflection.Metadata;
using System.Reflection.Metadata.Ecma335;
using System.Reflection.PortableExecutable;

using var stream = File.OpenRead(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
using var peReader = new PEReader(stream);
var mr = peReader.GetMetadataReader();

foreach (var handle in mr.MethodDefinitions)
{
    var m = mr.GetMethodDefinition(handle);
    string mName = mr.GetString(m.Name);
    var type = mr.GetTypeDefinition(m.GetDeclaringType());
    string tName = mr.GetString(type.Name);
    if (tName == "RSZFile" && mName == "InstanceUnflatten")
    {
        var body = peReader.GetMethodBody(m.RelativeVirtualAddress);
        var il = body.GetILBytes();
        for (int i = 0x80; i < 0x1B0; i++)
        {
            if (il[i] == 0x72)
            {
                int tok = BitConverter.ToInt32(il, i + 1);
                var tokHandle = MetadataTokens.Handle(tok);
                if (tokHandle.Kind == HandleKind.String)
                {
                    Console.WriteLine($"{i:X4} ldstr: {mr.GetUserString((UserStringHandle)tokHandle)}");
                }
            }
        }
    }
}
