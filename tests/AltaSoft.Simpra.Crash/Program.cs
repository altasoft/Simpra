namespace AltaSoft.Simpra.Crash
{
    /// <summary>
    /// Child process for the resource-exhaustion probes. A stack overflow cannot be caught in .NET, so a program that
    /// might overflow runs here instead of in the test host.
    /// Usage: <c>AltaSoft.Simpra.Crash &lt;file with Simpra code&gt; [sync|async] [stack size in MB, default 1]</c>. Exit code 0 means <c>Execute</c> returned.
    /// An unhandled exception gives a non-zero exit code, and a stack overflow ends the process (0xC00000FD on Windows).
    /// </summary>
    public static class Program
    {
        public static int Main(string[] args)
        {
            var code = File.ReadAllText(args[0]);
            var async = args.Length > 1 && args[1] == "async";

            // The work runs on a thread with an explicit stack (1 MB by default, the Windows main-thread size), so that the
            // overflow threshold does not depend on the OS: Linux main threads typically have 8 MB.
            var stackMegabytes = args.Length > 2 ? int.Parse(args[2], System.Globalization.CultureInfo.InvariantCulture) : 1;
            var thread = new Thread(() => Run(code, async), stackMegabytes * 1024 * 1024);
            thread.Start();
            thread.Join();
            return 0;
        }

        private static void Run(string code, bool async)
        {
            var simpra = new Simpra();

            var result = async
                ? simpra.ExecuteAsync<decimal, CrashModel>(new CrashModel(), code, null, CancellationToken.None).GetAwaiter().GetResult()
                : simpra.Execute<decimal, CrashModel>(new CrashModel(), code, null);

            Console.WriteLine(result);
        }
    }

    /// <summary>
    /// An empty data model.
    /// </summary>
    public sealed class CrashModel
    {
    }
}
