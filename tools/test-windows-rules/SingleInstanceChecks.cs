using System.Diagnostics;
using System.Reflection;
using KillDialog;

internal static class SingleInstanceChecks
{
    internal const string WorkerArgument = "--single-instance-worker";

    internal static void Worker(string name)
    {
        Console.WriteLine("ready");
        if (Console.ReadLine() != "start") return;
        if (!SingleInstance.Run(name, () =>
        {
            Console.WriteLine("owner");
            Console.ReadLine(); // Keep the production locks until stopped or killed.
        })) Console.WriteLine("duplicate");
    }

    internal static void Run()
    {
        var name = "KillDialogTest-" + Guid.NewGuid().ToString("N");
        using (var oldVersion = new Mutex(false, @"Local\" + name))
            Require(!SingleInstance.Run(name, () => { }), "respect an existing legacy process");
        using (var otherSession = new Mutex(false, @"Global\" + name))
            Require(!SingleInstance.Run(name, () => { }), "respect the machine lock without a local lock");

        var workers = new List<Process>();
        try
        {
            for (int i = 0; i < 12; i++)
            {
                var start = new ProcessStartInfo(Environment.ProcessPath!)
                {
                    UseShellExecute = false, RedirectStandardInput = true, RedirectStandardOutput = true
                };
                if (string.Equals(Path.GetFileNameWithoutExtension(start.FileName), "dotnet", StringComparison.OrdinalIgnoreCase))
                    start.ArgumentList.Add(Assembly.GetExecutingAssembly().Location);
                start.ArgumentList.Add(WorkerArgument);
                start.ArgumentList.Add(name);
                workers.Add(Process.Start(start)!);
            }
            foreach (var worker in workers) Require(Read(worker) == "ready", "worker ready");
            foreach (var worker in workers) worker.StandardInput.WriteLine("start");

            var owners = workers.Where(worker => Read(worker) switch
            {
                "owner" => true,
                "duplicate" => false,
                var result => throw new InvalidOperationException("Unexpected worker result: " + result)
            }).ToArray();
            Require(owners.Length == 1, "exactly one winner across 12 simultaneous launches");
            using (var previous = new Mutex(false, @"Local\" + name, out bool newLegacy))
                Require(!newLegacy, "running instance excludes older builds in its session");
            var owner = owners.Single();
            foreach (var duplicate in workers.Where(p => p != owner))
                Require(duplicate.WaitForExit(5000) && duplicate.ExitCode == 0, "duplicate exits normally");
            owner.Kill();
            Require(owner.WaitForExit(5000), "owner terminated forcibly");
            Require(SingleInstance.Run(name, () => { }), "restart after owner death");
            Require(SingleInstance.Run(name, () => { }), "restart after clean release");
        }
        finally
        {
            foreach (var worker in workers)
            {
                if (!worker.HasExited) { worker.Kill(); worker.WaitForExit(); }
                worker.Dispose();
            }
        }
        Console.WriteLine("Single-instance checks passed: global reservation, legacy compatibility, 12-process race, crash and clean restart");
    }

    private static string? Read(Process worker) =>
        worker.StandardOutput.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(20)).GetAwaiter().GetResult();

    private static void Require(bool value, string label)
    {
        if (!value) throw new InvalidOperationException(label);
    }
}
