using System;
using System.IO;
using System.Reflection.Metadata;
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
        if (il[i] == 0x72) // ldstr
        {
            int tok = BitConverter.ToInt32(il, i + 1);
            if (tok == 0x7001f49c)
            {
                var type = mr.GetTypeDefinition(m.GetDeclaringType());
                Console.WriteLine("Direct ldstr found in: " + mr.GetString(type.Name) + "." + mr.GetString(m.Name));
            }
        }
        if (il[i] == 0x7E) // ldsfld
        {
            int tok = BitConverter.ToInt32(il, i + 1);
            if (tok == 0x04000d45)
            {
                var type = mr.GetTypeDefinition(m.GetDeclaringType());
                Console.WriteLine("ldsfld 0x04000d45 found in: " + mr.GetString(type.Name) + "." + mr.GetString(m.Name));
            }
        }
    }
}
