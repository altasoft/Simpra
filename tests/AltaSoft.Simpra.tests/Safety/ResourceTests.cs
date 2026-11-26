using System.Diagnostics;
using System.Text;

namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// G4/G6/G7 (resource limits): nesting depth (stack), output size (memory) and regex running time.
    /// </summary>
    /// <remarks>
    /// The class is in a non-parallel collection: the regex test compares running times, which other tests running
    /// at the same time would distort.
    /// </remarks>
    [Collection(NonParallelCollection.Name)]
    public class ResourceTests
    {
        private const string CrashProject = "AltaSoft.Simpra.Crash";

        // ---- G7: stack ----

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(10, false)]
        [InlineData(10, true)]
        [InlineData(100, false)]
        [InlineData(100, true)]
        public void Guarantee_G7_ModerateNesting_Compiles(int depth, bool async)
        {
            // Only depths that the child process AltaSoft.Simpra.Crash survived are run in the test host:
            // 200 passed in Debug and Release on the 1 MB child thread on Windows, 300 already overflows in Release
            // (see Finding_G7_DeepNesting_CrashesProcess).
            var result = SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), Nested(depth), async);

            Assert.Equal(1m, result);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(100, false)]
        [InlineData(100, true)]
        public void Guarantee_G7_ModerateNesting_RunsInChildProcess(int depth, bool async)
        {
            // 100, not the 200 measured on Windows: stack frame sizes on Linux (CI) were not measured, so the margin is kept wide.
            var (exitCode, _) = RunChild(Nested(depth), async);

            Assert.Equal(0, exitCode);
        }

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [InlineData(1_000, false)]
        [InlineData(1_000, true)]
        [InlineData(100_000, false)]
        [InlineData(100_000, true)]
        public void Finding_G7_DeepNesting_CrashesProcess(int depth, bool async)
        {
            // SAFE BEHAVIOUR: a nesting depth beyond what the parser can handle is rejected with a SimpraException
            // and the process survives. Lean: G7_depth bounds only the model's own recursion, not the ANTLR parser
            // (SimpraParser.exp, seen in the child's stderr) that overflows here. The crash is an uncatchable stack overflow,
            // so it runs in a child process, on a thread with a fixed 1 MB stack so that the result is the same on every OS.
            // The exit code differs by OS (0xC00000FD on Windows, SIGABRT/134 on Linux), so only "not 0" is asserted.
            var (exitCode, error) = RunChild(Nested(depth), async);

            Assert.NotEqual(0, exitCode);
            Assert.Contains("Stack overflow", error, StringComparison.Ordinal);
        }

        // ---- G6: memory ----

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [InlineData(10, false)]
        [InlineData(10, true)]
        [InlineData(20, false)]
        [InlineData(20, true)]
        public void Finding_G6_StringDoubling_GrowsExponentially(int k, bool async)
        {
            // SAFE BEHAVIOUR: a program of k+2 lines cannot build a string of 2^(k+1) characters; there is a size limit.
            // A .NET string holds about 2^30 characters, so at k of about 30 the program gives OutOfMemoryException (not run here).
            // Lean: G6_cex_exponential (dblProg).
            var code = "let a = 'xx'\n" + string.Concat(Enumerable.Repeat("a = a + a\n", k)) + "return length(a)";

            var result = SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), code, async);

            Assert.Equal((decimal)Math.Pow(2, k + 1), result);
        }

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [InlineData(10, false)]
        [InlineData(10, true)]
        [InlineData(20, false)]
        [InlineData(20, true)]
        public void Finding_G6_ListDoubling_GrowsExponentially(int k, bool async)
        {
            // SAFE BEHAVIOUR: as for strings, a linear program cannot build a list of 2^(k+1) elements.
            // Lean: G6_cex_exponential (dblProg).
            var code = "let l = [1, 2]\n" + string.Concat(Enumerable.Repeat("l += l\n", k)) + "return length(l)";

            var result = SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), code, async);

            Assert.Equal((decimal)Math.Pow(2, k + 1), result);
        }

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [InlineData(false)]
        [InlineData(true)]
        public void Finding_G6_StringRepeat_BuildsLargeStringFromThreeTokens(bool async)
        {
            // SAFE BEHAVIOUR: `'x' * k` for a huge k is rejected or bounded; the output size is limited.
            // Here k is large but safe. With k = 2_000_000_000 the program is the same three tokens and needs 4 GB.
            // Lean: G6_cex_repeat.
            var result = SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), "return length('x' * 1000000)", async);

            Assert.Equal(1_000_000m, result);
        }

        // ---- G4: regex time ----

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [InlineData(false)]
        [InlineData(true)]
        public void Finding_G4_RegexNoTimeout(bool async)
        {
            // SAFE BEHAVIOUR: a regex that backtracks catastrophically is stopped by a match timeout
            // (RegexMatchTimeoutException turned into a SimpraException) or runs in linear time.
            // Observed: no timeout, and the time grows exponentially with the input length: each extra 'a' doubles it.
            // Each length is run three times and the minimum is taken, which removes scheduling noise.
            var short18 = BestOfThree(18, async);
            var long22 = BestOfThree(22, async);

            // 22 - 18 = 4 extra characters give a ratio of about 2^4 = 16 for a fully exponential cost.
            Assert.True(long22 > 8 * short18, $"Expected exponential growth: 18 chars took {short18.TotalMilliseconds} ms, 22 chars took {long22.TotalMilliseconds} ms.");
        }

        private static TimeSpan BestOfThree(int length, bool async)
        {
            var input = new string('a', length) + "!";
            var run = SafetyRunner.CompileToDelegate<bool, SafetyModel>($"return '{input}' matches '^(a+)+$'", async);
            var model = new SafetyModel();
            var best = TimeSpan.MaxValue;

            for (var i = 0; i < 3; i++)
            {
                var stopwatch = Stopwatch.StartNew();
                var matched = run(model);
                stopwatch.Stop();

                // No RegexMatchTimeoutException was thrown, and the answer is simply false.
                Assert.False(matched);
                if (stopwatch.Elapsed < best)
                    best = stopwatch.Elapsed;
            }

            return best;
        }

        // ---- helpers ----

        /// <summary>
        /// <c>return ((((1))))</c> with <paramref name="depth"/> pairs of parentheses.
        /// </summary>
        private static string Nested(int depth) => "return " + new string('(', depth) + "1" + new string(')', depth);

        /// <summary>
        /// Runs <paramref name="code"/> in the child process <c>AltaSoft.Simpra.Crash</c>, which can be killed by a stack
        /// overflow without taking the test host with it. The test project has a <c>ProjectReference</c> to it with
        /// <c>ReferenceOutputAssembly="false"</c>, which builds it first but does not copy it. Its output is found next
        /// to this project's output, <c>tests/AltaSoft.Simpra.Crash/bin/&lt;configuration&gt;/net10.0</c>, and started with
        /// <c>dotnet &lt;dll&gt;</c> so that no apphost is needed.
        /// </summary>
        private static (int ExitCode, string StandardError) RunChild(string code, bool async)
        {
            var framework = new DirectoryInfo(AppContext.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
            var configuration = framework.Parent!.Name;
            var testsRoot = framework.Parent.Parent!.Parent!.Parent!.FullName;
            var dll = Path.Combine(testsRoot, CrashProject, "bin", configuration, "net10.0", CrashProject + ".dll");
            Assert.True(File.Exists(dll), $"Child process not built: {dll}");

            var file = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N") + ".simpra");
            File.WriteAllText(file, code, Encoding.UTF8);

            try
            {
                var startInfo = new ProcessStartInfo(Environment.GetEnvironmentVariable("DOTNET_HOST_PATH") ?? "dotnet")
                {
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    UseShellExecute = false
                };
                startInfo.ArgumentList.Add(dll);
                startInfo.ArgumentList.Add(file);
                startInfo.ArgumentList.Add(async ? "async" : "sync");

                using var process = Process.Start(startInfo)!;
                var output = process.StandardOutput.ReadToEndAsync();
                var error = process.StandardError.ReadToEndAsync();

                if (!process.WaitForExit(TimeSpan.FromSeconds(30)))
                {
                    process.Kill(true);
                    process.WaitForExit();
                    Assert.Fail("The child process did not finish in 30 seconds.");
                }

                output.GetAwaiter().GetResult();
                return (process.ExitCode, error.GetAwaiter().GetResult());
            }
            finally
            {
                File.Delete(file);
            }
        }
    }
}
