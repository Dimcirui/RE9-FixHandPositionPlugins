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
        if (il[i] == 0x72)
        {
            int tok = BitConverter.ToInt32(il, i + 1);
            try {
                var tokHandle = MetadataTokens.Handle(tok);
                if (tokHandle.Kind == HandleKind.String && mr.GetUserString((UserStringHandle)tokHandle) == "rsz_json_path")
                {
                    var type = mr.GetTypeDefinition(m.GetDeclaringType());
                    Console.WriteLine("Method: " + mr.GetString(type.Name) + "." + mr.GetString(m.Name));
                }
            } catch {}
        }
    }
}
