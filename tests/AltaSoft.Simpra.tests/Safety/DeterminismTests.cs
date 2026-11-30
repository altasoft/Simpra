using System.Globalization;

namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// G11 (determinism, culture) and G14 (directive scoping).
    /// </summary>
    public class DeterminismTests
    {
        private const string CaseInsensitiveCode = "$case_sensitive off\r\nreturn 'a' is 'A'";
        private const string CaseSensitiveCode = "return 'a' is 'A'";

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G11_StringOfNumber_IndependentOfCulture(bool async)
        {
            var enUs = RunInCulture("en-US", () => SafetyRunner.Run<string, SafetyModel>(new SafetyModel(), "return string(1.5)", async));
            var deDe = RunInCulture("de-DE", () => SafetyRunner.Run<string, SafetyModel>(new SafetyModel(), "return string(1.5)", async));

            Assert.Equal(enUs, deDe);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G11_DateParsing_IndependentOfCulture(bool async)
        {
            var enUs = RunInCulture("en-US", () => SafetyRunner.Run<DateTime, SafetyModel>(new SafetyModel(), "return date('01/02/2026')", async));
            var deDe = RunInCulture("de-DE", () => SafetyRunner.Run<DateTime, SafetyModel>(new SafetyModel(), "return date('01/02/2026')", async));

            Assert.Equal(enUs, deDe);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G14_CaseSensitivityDoesNotLeakBetweenRuns(bool async)
        {
            var insensitive = SafetyRunner.CompileToDelegate<bool, SafetyModel>(CaseInsensitiveCode, async);
            var sensitive = SafetyRunner.CompileToDelegate<bool, SafetyModel>(CaseSensitiveCode, async);
            var model = new SafetyModel();

            Assert.True(insensitive(model));
            Assert.False(sensitive(model));

            var results = new bool[100];
            Parallel.For(0, 100, i =>
            {
                Assert.True(insensitive(model));
                results[i] = sensitive(model);
            });

            Assert.All(results, Assert.False);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G14_MutableDirectiveInDeadBranch_DoesNotEnableWrites(bool async)
        {
            // `$mutable on` inside a branch that never runs does not enable the writes after it: a nested `$mutable on` is
            // rejected at compile time, and the model is unchanged. Fixed finding F6: under DefaultImmutable the program
            // returned 1 and set the model's Amount to 1, so a script bypassed the host's mutability policy.
            // Lean: G14_nestedMutableRejected, G14_mutableNotTextual (g14Prog / g14Plain).
            const string deadBranch = "if false then\r\n$mutable on\r\nend\r\nAmount = 1\r\nreturn Amount";
            const string plain = "Amount = 1\r\nreturn Amount";
            var options = new SimpraCompilerOptions { MutabilityOption = MutabilityOption.DefaultImmutable };
            var model = new SafetyModel();

            Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), plain, async, options));
            var nested = Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(model, deadBranch, async, options));
            Assert.Contains("only at the top level", nested.Message, StringComparison.Ordinal);
            Assert.Equal(50m, model.Amount);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G14_TopLevelMutableOn_StillEnablesWrites(bool async)
        {
            // The F6 fix must not break the supported form: `$mutable on` at the top level under DefaultImmutable.
            var options = new SimpraCompilerOptions { MutabilityOption = MutabilityOption.DefaultImmutable };
            var model = new SafetyModel();

            Assert.Equal(7m, SafetyRunner.Run<decimal, SafetyModel>(model, "$mutable on\r\nAmount = 7\r\nreturn Amount", async, options));
            Assert.Equal(7m, model.Amount);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G14_NestedRun_KeepsOuterCaseSensitivity(bool async)
        {
            // A Simpra run started from a host callback does not change the outer run's `$case_sensitive off`: `after` is
            // true like `before`. Fixed finding F9: the nested run left the AsyncLocal flag (StringComparisonContext)
            // case-sensitive, so `after` was false. Every program now restores the caller's flag when it ends
            // (RestoringCaseSensitivity). Outside the Lean model (G14_directiveScope docstring).
            const string code = "$case_sensitive off\r\nlet before = 'a' is 'A'\r\nlet nested = NestedRun()\r\nlet after = 'a' is 'A'\r\nreturn before and not nested and after";

            Assert.True(SafetyRunner.Run<bool, SafetyModel, SafetyFunctions>(new SafetyModel(), new SafetyFunctions(), code, async));
        }

        private static T RunInCulture<T>(string culture, Func<T> action)
        {
            var original = CultureInfo.CurrentCulture;
            try
            {
                CultureInfo.CurrentCulture = CultureInfo.GetCultureInfo(culture);
                return action();
            }
            finally
            {
                CultureInfo.CurrentCulture = original;
            }
        }
    }
}
