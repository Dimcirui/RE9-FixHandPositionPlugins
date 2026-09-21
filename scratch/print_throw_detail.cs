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
        
        // print il from 0x0070 to 0x0100
        Console.WriteLine("--- 0x0070 to 0x00F0 ---");
        for (int i = 0x70; i < 0xF0; i++)
        {
            byte op = il[i];
            string detail = $"{i:X4}: {op:X2}";
            if (op == 0x72) // ldstr
            {
                int tok = BitConverter.ToInt32(il, i + 1);
                var tokHandle = MetadataTokens.Handle(tok);
                if (tokHandle.Kind == HandleKind.String)
                    detail += $" ldstr '{mr.GetUserString((UserStringHandle)tokHandle)}'";
            }
            else if (op == 0x28 || op == 0x6F || op == 0x73) // call, callvirt, newobj
            {
                int tok = BitConverter.ToInt32(il, i + 1);
                var tokHandle = MetadataTokens.Handle(tok);
                if (tokHandle.Kind == HandleKind.MemberReference)
                    detail += $" call {mr.GetString(mr.GetMemberReference((MemberReferenceHandle)tokHandle).Name)}";
                else if (tokHandle.Kind == HandleKind.MethodDefinition)
                    detail += $" call {mr.GetString(mr.GetMethodDefinition((MethodDefinitionHandle)tokHandle).Name)}";
            }
            Console.WriteLine(detail);
        }
    }
}
