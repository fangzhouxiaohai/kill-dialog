using KillDialog;

if (args is [SingleInstanceChecks.WorkerArgument, var name])
{
    SingleInstanceChecks.Worker(name);
    return;
}
SingleInstanceChecks.Run();

var path = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString(), "rules.json");
var exe = @"C:\Apps\Messenger.exe";
var rules = new RegisteredRules(path);
string[] anchors = ["Explore our new workspace", "A quick tour of the updated sidebar"];
rules.Save(new RegisteredRule(exe, anchors));
var pixels = new byte[VisualSignature.Columns * VisualSignature.Rows];
var random = new Random(116);
random.NextBytes(pixels);
var image = new VisualSignature(192, 144, pixels);
rules.Save(new RegisteredRule(exe, [], image));
rules.Save(new RegisteredRule(exe, [], image));
try
{
    var loaded = new RegisteredRules(path);
    Check(loaded.Matches(exe.ToUpperInvariant(), ["Explore our NEW workspace!", "A quick tour of the updated side", "bar"]), "content across control boundaries");
    Check(!loaded.Matches(exe, [anchors[0]]), "partial text");
    Check(!loaded.Matches(@"C:\Other\Messenger.exe", anchors), "same name, different path");
    Check(loaded.Images(exe).Length == 1 && loaded.Images(@"C:\Other\Messenger.exe").Length == 0, "image scope and deduplication");
    Check(loaded.Images(exe)[0].Find(pixels, 32, 24), "persisted image");
    var scene = Enumerable.Repeat((byte)160, 80*50).ToArray();
    Check(!image.Find(scene, 80, 50), "unrelated same-brightness panel");
    for (int y = 0; y < 24; y++)
        Array.Copy(pixels, y * 32, scene, (y + 14) * 80 + 31, 32);
    Check(image.Find(scene, 80, 50), "image region inside larger panel");
    var withShadow = pixels.ToArray();
    for (int i = 0; i < withShadow.Length; i++)
        if (i % 32 == 0 || i % 32 == 31 || i / 32 == 0 || i / 32 == 23) withShadow[i] = 0;
    Check(image.Find(withShadow, 32, 24), "compositor border differs from UIA bounds");
    Array.Reverse(pixels);
    Check(!image.Find(scene, 80, 50), "unrelated equal-histogram panel");
    Check(!new VisualSignature(192,144,new byte[768]).Valid, "empty screenshot");
    var browserChecks = BrowserChecks.Run(Path.GetDirectoryName(path)!);
    Console.WriteLine($"10 Windows rule and image checks, {browserChecks} browser and category checks passed");
}
finally { Directory.Delete(Path.GetDirectoryName(path)!, true); }

static void Check(bool success, string label)
{
    if (!success) throw new Exception(label);
}
