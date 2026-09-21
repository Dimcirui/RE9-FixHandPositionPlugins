using System;
using System.IO;
using System.Reflection.Metadata;
using System.Reflection.Metadata.Ecma335;
using System.Reflection.PortableExecutable;

using var stream = File.OpenRead(@"F:\MakeMod\ContentEditor-win64\REE-Lib.dll");
using var peReader = new PEReader(stream);
var mr = peReader.GetMetadataReader();

foreach (int tok in new[] { 0x70019A24, 0x70000389, 0x70019A38 })
{
    var handle = MetadataTokens.Handle(tok);
    Console.WriteLine($"Token {tok:X8}: '{mr.GetUserString((UserStringHandle)handle)}'");
}
