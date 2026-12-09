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
            // (see Guarantee_G7_DeepScript_RejectedWithSimpraException).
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

        public static IEnumerable<object[]> DeepScripts() => SafetyAssert.OnBothPaths(
            ["parentheses 1 000", Nested(1_000)],
            ["parentheses 100 000", Nested(100_000)],
            ["unary minus 5 000", "return " + string.Concat(Enumerable.Repeat("- ", 5_000)) + "1"],
            ["nested when 5 000", "return " + string.Concat(Enumerable.Repeat("when true then ", 5_000)) + "1" + string.Concat(Enumerable.Repeat(" else 0 end", 5_000))],
            ["flat sum 50 000", "return " + string.Join("+", Enumerable.Repeat("1", 50_000))],
            ["flat and 50 000", "return when " + string.Join(" and ", Enumerable.Repeat("true", 50_000)) + " then 1 else 0 end"]);

        // Lengths where the sync path compiles but the async rewriters (ContinuationBuilder) overflowed the stack.
        public static IEnumerable<object[]> LongLogicalChains() => SafetyAssert.OnBothPaths(
            ["and 1 500", "return when " + string.Join(" and ", Enumerable.Repeat("true", 1_500)) + " then 1 else 0 end"],
            ["or 1 500", "return when " + string.Join(" or ", Enumerable.Repeat("false", 1_500)) + " then 1 else 0 end"]);

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(LongLogicalChains))]
        public void Guarantee_G7_LongLogicalChain_NeverCrashes(string shape, string code, bool async)
        {
            // An `and`/`or` chain of 1 500 terms compiles on the sync path; on the async path it crashed the process in
            // ContinuationBuilder.VisitBinary (finding F1). The async rewriters now check the remaining stack too, so the
            // chain either compiles or is rejected with a SimpraException, never a stack overflow.
            var (exitCode, error) = RunChild(code, async);

            Assert.DoesNotContain("Stack overflow", error, StringComparison.Ordinal);
            Assert.True(exitCode == 0 || error.Contains(nameof(SimpraException), StringComparison.Ordinal), $"{shape}: {error[..Math.Min(error.Length, 300)]}");
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(DeepScripts))]
        public void Guarantee_G7_DeepScript_RejectedWithSimpraException(string shape, string code, bool async)
        {
            // A script too deep for the stack is rejected with a SimpraException and the process survives: nesting beyond
            // SimpraCompilerOptions.MaxNestingDepth (128) is rejected after parsing, and the parser and the visitor check the
            // remaining stack (RuntimeHelpers.EnsureSufficientExecutionStack) before every recursive step, which covers deep
            // nesting during parsing and long flat chains (whose parse tree is as deep as the chain is long).
            // Fixed finding F1: the ANTLR parser (SimpraParser.exp) or the visitor (VisitBinary) overflowed the stack and
            // the process died (0xC00000FD on Windows, SIGABRT/134 on Linux).
            // The child runs on a 1 MB thread; an unhandled SimpraException exits non-zero and is printed to stderr.
            // Lean: G7_depth bounds only the model's own recursion, not the parser (H3).
            var (exitCode, error) = RunChild(code, async);

            Assert.DoesNotContain("Stack overflow", error, StringComparison.Ordinal);
            Assert.NotEqual(0, exitCode);
            Assert.True(error.Contains(nameof(SimpraException), StringComparison.Ordinal), $"{shape}: {error[..Math.Min(error.Length, 300)]}");
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G7_MaxNestingDepth_IsExact(bool async)
        {
            // 128 levels compile; 129 are rejected with a message that names the option.
            Assert.Equal(1m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), Nested(SimpraCompilerOptions.DefaultMaxNestingDepth), async));

            var tooDeep = Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), Nested(SimpraCompilerOptions.DefaultMaxNestingDepth + 1), async));
            Assert.Contains(nameof(SimpraCompilerOptions.MaxNestingDepth), tooDeep.Message, StringComparison.Ordinal);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G7_MaxNestingDepth_IsConfigurable(bool async)
        {
            var strict = new SimpraCompilerOptions { MaxNestingDepth = 10 };

            Assert.Equal(1m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), Nested(10), async, strict));
            Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), Nested(11), async, strict));
        }

        [Fact]
        [Trait("Category", "SafetyGuarantee")]
        public void Guarantee_LimitOptions_RejectNonPositiveValues()
        {
            // A zero or negative limit is a host configuration error, reported when it is set (not as a script error).
            Assert.Throws<ArgumentOutOfRangeException>(() => new SimpraCompilerOptions { MaxNestingDepth = 0 });
            Assert.Throws<ArgumentOutOfRangeException>(() => new SimpraCompilerOptions { RegexTimeout = TimeSpan.Zero });
            Assert.Throws<ArgumentOutOfRangeException>(() => new SimpraCompilerOptions { RegexTimeout = TimeSpan.FromSeconds(-1) });
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G7_LongFlatChain_IsNotNesting(bool async)
        {
            // A chain does not count against MaxNestingDepth: 500 terms compile with the default limit of 128.
            var sum = "return " + string.Join("+", Enumerable.Repeat("1", 500));

            Assert.Equal(500m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), sum, async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_F28_NestedIfWithSimpleConditions_ParsesFast(bool async)
        {
            // Partial fix of F28: two-stage parsing (SLL first) parses nested `if` blocks with simple conditions in
            // linear time. Before: 100 levels took 1.1 s, 400 levels a minute.
            var code = string.Concat(Enumerable.Repeat("if true then\n", 100)) + "return 1\n" + string.Concat(Enumerable.Repeat("end\n", 100)) + "return 0";
            var stopwatch = Stopwatch.StartNew();

            SafetyRunner.Compile<decimal, SafetyModel>(code, async);
            stopwatch.Stop();

            Assert.True(stopwatch.Elapsed < TimeSpan.FromMilliseconds(300), $"100 nested `if`s took {stopwatch.ElapsedMilliseconds} ms to compile.");
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_F28_NestedIfWithCompoundConditions_RealisticDepth_ParsesFast(bool async)
        {
            // F28 is accepted (owner, 2026-11-30). With conditions such as `a > 1 and a < 100` (which could start a
            // chained comparison) the fast SLL parse gives up and full LL prediction takes about cubic time in the
            // nesting of `if` blocks: 60 levels 0.36 s, 120 levels 2.4 s, 200 levels 10 s. Cause: `extraIf: ELSE? IF …`
            // (SimpraParser.g4). No real rule nests that deep, so the grammar is kept. This test pins that a realistic
            // depth stays fast. Outside the Lean model (H3).
            var code = string.Concat(Enumerable.Repeat("if Amount > 1 and Amount < 100 then\n", 30)) + "return 1\n" + string.Concat(Enumerable.Repeat("end\n", 30)) + "return 0";
            var stopwatch = Stopwatch.StartNew();

            SafetyRunner.Compile<decimal, SafetyModel>(code, async);
            stopwatch.Stop();

            Assert.True(stopwatch.Elapsed < TimeSpan.FromMilliseconds(500), $"30 nested `if`s took {stopwatch.ElapsedMilliseconds} ms to compile.");
        }

        // ---- G6: memory ----

        // SimpraCompilerOptions.MaxValueSize (default 1 048 576) limits the strings and lists a script builds (F2, F3 fixed).

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G6_SmallDoubling_StillRuns(bool async)
        {
            // A limit must not reject ordinary programs: 2^11 = 2 048 characters and elements.
            var text = "let a = 'xx'\n" + string.Concat(Enumerable.Repeat("a = a + a\n", 10)) + "return length(a)";
            var list = "let l = [1, 2]\n" + string.Concat(Enumerable.Repeat("l += l\n", 10)) + "return length(l)";

            Assert.Equal(2_048m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), text, async));
            Assert.Equal(2_048m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), list, async));
        }

        public static IEnumerable<object[]> GrowingScripts() => SafetyAssert.OnBothPaths(
            ["string doubling", "let a = 'xx'\n" + string.Concat(Enumerable.Repeat("a = a + a\n", 20)) + "return length(a)"],
            ["string +=", "let a = 'xx'\n" + string.Concat(Enumerable.Repeat("a += a\n", 20)) + "return length(a)"],
            ["list doubling", "let l = [1, 2]\n" + string.Concat(Enumerable.Repeat("l += l\n", 20)) + "return length(l)"],
            ["list +", "let l = [1, 2]\n" + string.Concat(Enumerable.Repeat("l = l + l\n", 20)) + "return length(l)"],
            ["string repeat 2 000 000", "return length('x' * 2000000)"],
            ["string repeat 2 000 000 000", "return length('x' * 2000000000)"]);

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(GrowingScripts))]
        public void Guarantee_G6_ValueSize_HitsLimit(string shape, string code, bool async)
        {
            // A script cannot build a string or list larger than MaxValueSize: it stops with a SimpraException, checked
            // before the value is allocated. Fixed findings F2 (k + 2 lines built 2^(k+1) characters or elements; at k of
            // about 30, OutOfMemoryException) and F3 (`'x' * 2000000000`, three tokens, needed 4 GB).
            // Lean: G6_concat_bounded, G6_repeat_bounded (formerly the counterexamples G6_cex_exponential, G6_cex_repeat).
            var stopwatch = Stopwatch.StartNew();

            var error = Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), code, async));
            stopwatch.Stop();

            Assert.Contains(nameof(SimpraCompilerOptions.MaxValueSize), error.Message, StringComparison.Ordinal);
            Assert.True(stopwatch.Elapsed < TimeSpan.FromSeconds(5), $"{shape} took {stopwatch.ElapsedMilliseconds} ms.");
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G6_MaxValueSize_IsConfigurable(bool async)
        {
            var strict = new SimpraCompilerOptions { MaxValueSize = 10 };

            Assert.Equal(10m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), "return length('x' * 10)", async, strict));
            Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), "return length('x' * 11)", async, strict));
            Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), "let l = [1, 2, 3, 4, 5, 6]\r\nl += l\r\nreturn length(l)", async, strict));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G6_ModelValues_AreNotLimited(bool async)
        {
            // The limit is on values a script builds; reading a model list larger than the limit is fine.
            var strict = new SimpraCompilerOptions { MaxValueSize = 2 };

            Assert.Equal(3m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), "return length(Values)", async, strict));
        }

        // ---- G4: regex time ----

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public async Task Guarantee_G4_CatastrophicRegex_IsBounded(bool async)
        {
            // A regex that backtracks catastrophically stops with a SimpraException once it exceeds
            // SimpraCompilerOptions.RegexTimeout (default 1 s). Fixed finding F4: there was no timeout, and each extra 'a'
            // doubled the time, so this input ran for about 12 s and a slightly longer one for hours.
            // Lean: G4_terminates (termination is not a time bound).
            // The run is on a worker task, so that the test itself never hangs (it would if the timeout were missing).
            var input = new string('a', RegexBombLength) + "!";
            var run = SafetyRunner.CompileToDelegate<bool, SafetyModel>($"return '{input}' matches '^(a+)+$'", async);
            var task = Task.Run(() => run(new SafetyModel()));
            var finished = await Task.WhenAny(task, Task.Delay(s_regexBudget)) == task;

            Assert.True(finished, $"The match did not finish in {s_regexBudget.TotalMilliseconds} ms and was not stopped by a timeout.");
            var exception = await Record.ExceptionAsync(() => task);
            if (exception is not null)
                Assert.IsType<SimpraException>(exception);
            else
                Assert.False(await task);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData("matches '^(a+)+$'", false)]
        [InlineData("matches '^(a+)+$'", true)]
        [InlineData("like '%a%a%a%a%a%a%a%a%b'", false)]
        [InlineData("like '%a%a%a%a%a%a%a%a%b'", true)]
        public void Guarantee_G4_RegexTimeout_IsConfigurable(string comparison, bool async)
        {
            // With a 50 ms timeout, a backtracking `matches` or `like` stops quickly, and the error names the option.
            var options = new SimpraCompilerOptions { RegexTimeout = TimeSpan.FromMilliseconds(50) };
            var input = new string('a', RegexBombLength) + "!";
            var stopwatch = Stopwatch.StartNew();

            var timedOut = Assert.Throws<SimpraException>(() => SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), $"return '{input}' {comparison}", async, options));
            stopwatch.Stop();

            Assert.Contains(nameof(SimpraCompilerOptions.RegexTimeout), timedOut.Message, StringComparison.Ordinal);
            Assert.True(stopwatch.Elapsed < TimeSpan.FromSeconds(2), $"Took {stopwatch.ElapsedMilliseconds} ms.");
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G4_OrdinaryRegex_Unaffected(bool async)
        {
            Assert.True(SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), "return 'GE29TB0000000000000000' matches '^GE[0-9]{2}[A-Z]{2}[0-9]{16}$'", async));
            Assert.True(SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), "return 'transfer fee' like '%fee'", async));
        }

        /// <summary>
        /// Length of the run of <c>a</c>s for <see cref="Guarantee_G4_CatastrophicRegex_IsBounded"/>. Measured
        /// (2026-11-27, Windows, Debug build): 27 characters take about 6 s, so 28 take about 12 s.
        /// </summary>
        private const int RegexBombLength = 28;

        /// <summary>
        /// Time a bounded match may take, including a match timeout. A timeout fix must use a match timeout of at most
        /// about 2 s, or this test cannot tell it from the unbounded match.
        /// </summary>
        private static readonly TimeSpan s_regexBudget = TimeSpan.FromSeconds(3);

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
