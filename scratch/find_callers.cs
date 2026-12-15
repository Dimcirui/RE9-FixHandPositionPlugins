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
    var body = peReader.GetMethodBody(m.RelativeVirtualAddress);
    var il = body.GetILBytes();
    for (int i = 0; i < il.Length - 4; i++)
    {
        if (il[i] == 0x28 || il[i] == 0x6F) // call or callvirt
        {
            int tok = BitConverter.ToInt32(il, i + 1);
            try
            {
                var tokHandle = MetadataTokens.Handle(tok);
                if (tokHandle.Kind == HandleKind.MethodDefinition)
                {
                    var targetM = mr.GetMethodDefinition((MethodDefinitionHandle)tokHandle);
                    if (mr.GetString(targetM.Name) == "GetGameRszJsonPath")
                    {
                        var type = mr.GetTypeDefinition(m.GetDeclaringType());
                        Console.WriteLine($"GetGameRszJsonPath called from: {mr.GetString(type.Name)}.{mr.GetString(m.Name)}");
                    }
                }
            }
            catch {}
        }
    }
}
