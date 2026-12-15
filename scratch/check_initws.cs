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
        Console.WriteLine($"=== {tName}.{mName} ===");
        var body = peReader.GetMethodBody(m.RelativeVirtualAddress);
        var il = body.GetILBytes();
        for (int i = 0; i < il.Length; i++)
        {
            byte op = il[i];
            if (op == 0x28 || op == 0x6F || op == 0x73 || op == 0x72 || op == 0x7E || op == 0x7B)
            {
                if (i + 4 < il.Length)
                {
                    int tok = BitConverter.ToInt32(il, i + 1);
                    try
                    {
                        var tokHandle = MetadataTokens.Handle(tok);
                        string info = "";
                        if (tokHandle.Kind == HandleKind.MemberReference)
                            info = "call " + mr.GetString(mr.GetMemberReference((MemberReferenceHandle)tokHandle).Name);
                        else if (tokHandle.Kind == HandleKind.MethodDefinition)
                            info = "call " + mr.GetString(mr.GetMethodDefinition((MethodDefinitionHandle)tokHandle).Name);
                        else if (tokHandle.Kind == HandleKind.FieldDefinition)
                            info = "field " + mr.GetString(mr.GetFieldDefinition((FieldDefinitionHandle)tokHandle).Name);
                        else if (tokHandle.Kind == HandleKind.String)
                            info = "str '" + mr.GetUserString((UserStringHandle)tokHandle) + "'";
                        if (!string.IsNullOrEmpty(info))
                            Console.WriteLine($"  {i:X4}: op {op:X2} ({info})");
                    }
                    catch {}
                }
            }
        }
    }
}
