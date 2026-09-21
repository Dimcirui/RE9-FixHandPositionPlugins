using System;
using System.IO;
using System.Reflection.Metadata;
using System.Reflection.Metadata.Ecma335;
using System.Reflection.PortableExecutable;

using var stream = File.OpenRead(@"F:\MakeMod\ContentEditor-win64\ContentEditor.App.dll");
using var peReader = new PEReader(stream);
var mr = peReader.GetMetadataReader();

var handle = MetadataTokens.MemberReferenceHandle(0x02C7);
var memRef = mr.GetMemberReference(handle);
Console.WriteLine("Name: " + mr.GetString(memRef.Name));
var parent = memRef.Parent;
if (parent.Kind == HandleKind.TypeReference)
{
    var tr = mr.GetTypeReference((TypeReferenceHandle)parent);
    Console.WriteLine("Class: " + mr.GetString(tr.Namespace) + "." + mr.GetString(tr.Name));
}
else if (parent.Kind == HandleKind.TypeDefinition)
{
    var td = mr.GetTypeDefinition((TypeDefinitionHandle)parent);
    Console.WriteLine("Class Def: " + mr.GetString(td.Namespace) + "." + mr.GetString(td.Name));
}
