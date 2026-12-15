using System;
using System.IO;
using System.Reflection.Metadata;
using System.Reflection.PortableExecutable;

using var stream = File.OpenRead(@"F:\MakeMod\ContentEditor-win64\ContentEditor.App.dll");
using var peReader = new PEReader(stream);
var mr = peReader.GetMetadataReader();

foreach (var handle in mr.TypeDefinitions)
{
    var type = mr.GetTypeDefinition(handle);
    string typeName = mr.GetString(type.Name);
    if (typeName.Contains("WindowHandlerFactory") || typeName.Contains("EditorWindow"))
    {
        Console.WriteLine($"Type: {typeName}");
        foreach (var mHandle in type.GetMethods())
        {
            var m = mr.GetMethodDefinition(mHandle);
            Console.WriteLine($"  Method: {mr.GetString(m.Name)}");
        }
    }
}
