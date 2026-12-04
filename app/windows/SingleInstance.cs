namespace KillDialog;

internal static class SingleInstance
{
    internal static bool Run(string name, Action start)
    {
        using var machine = TryCreate(@"Global\" + name);
        if (machine is null) return false;

        // Older releases reserve only this session-local name.
        using var session = TryCreate(@"Local\" + name);
        if (session is null) return false;

        start();
        return true;
    }

    private static Mutex? TryCreate(string name)
    {
        try
        {
            // Atomic name creation elects the owner. The handle's lifetime is the reservation.
            var handle = new Mutex(false, name, out bool created);
            if (created) return handle;
            handle.Dispose();
        }
        catch (UnauthorizedAccessException) { } // Another account can own the global name.
        catch (WaitHandleCannotBeOpenedException) { } // The name is already reserved.
        return null;
    }
}
