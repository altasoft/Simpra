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
        [Trait("Category", "SafetyFinding")]
        [InlineData(false)]
        [InlineData(true)]
        public void Finding_G14_MutableDirectiveIsTextual(bool async)
        {
            // SAFE BEHAVIOUR: `$mutable on` inside a branch that never runs does not enable the writes after it; the
            // program is rejected like the same program without the dead branch.
            // Lean: G14_mutableIsTextual (g14Prog / g14Plain).
            const string deadBranch = "if false then\r\n$mutable on\r\nend\r\nAmount = 1\r\nreturn Amount";
            const string plain = "Amount = 1\r\nreturn Amount";
            var options = new SimpraCompilerOptions { MutabilityOption = MutabilityOption.DefaultImmutable };
            var model = new SafetyModel();

            Assert.Equal(1m, SafetyRunner.Run<decimal, SafetyModel>(model, deadBranch, async, options));
            Assert.Equal(1m, model.Amount);
            Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), plain, async, options));
        }

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [InlineData(false)]
        [InlineData(true)]
        public void Finding_G14_NestedRunResetsOuterCaseSensitivity(bool async)
        {
            // SAFE BEHAVIOUR: a Simpra run started from a host callback does not change the outer run's
            // `$case_sensitive off`: `after` is true like `before`. Observed (sync and async): the nested run resets the
            // AsyncLocal flag (StringComparisonContext, SimpraParserVisitor.cs:51) to case-sensitive, and the outer
            // run's later comparisons are case-sensitive. Outside the Lean model (G14_directiveScope docstring).
            const string code = "$case_sensitive off\r\nlet before = 'a' is 'A'\r\nlet nested = NestedRun()\r\nlet after = 'a' is 'A'\r\nreturn before and not nested and not after";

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
