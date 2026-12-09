namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// G5 (evaluation cost): how many times a host function runs for one occurrence in the source.
    /// </summary>
    public class EvaluationCountTests
    {
        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G5_PlainComparison_CallsHostOnce(bool async)
        {
            var functions = new SafetyFunctions();

            Assert.True(SafetyRunner.Run<bool, SafetyModel, SafetyFunctions>(new SafetyModel(), functions, "return F() < 5", async));
            Assert.Equal(1, functions.Calls);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(1, false)]
        [InlineData(1, true)]
        [InlineData(2, false)]
        [InlineData(2, true)]
        [InlineData(3, false)]
        [InlineData(3, true)]
        public void Guarantee_G5_ChainedComparison_EvaluatesLeftOperandOnce(int depth, bool async)
        {
            // `x < 5 and > 0` evaluates `x` once, so `F()`, which occurs once in the source, runs once whatever the nesting
            // depth. Fixed finding F5: it ran 2, 4 and 8 times at depths 1, 2 and 3 (2^depth), so a host function with a
            // side effect (a payment, a log entry) ran that many times. Lean: G5_chained_linear (chainNest), formerly
            // the counterexample G5_cex_chained.
            var functions = new SafetyFunctions();

            var result = SafetyRunner.Run<decimal, SafetyModel, SafetyFunctions>(new SafetyModel(), functions, "return " + ChainNest(depth), async);

            Assert.Equal(1m, result);
            Assert.Equal(1, functions.Calls);
        }

        /// <summary>
        /// <c>chainNest 0 = F()</c>, <c>chainNest (n+1) = when (chainNest n) &lt; 5 and &gt; 0 then 1 else 1 end</c>.
        /// </summary>
        private static string ChainNest(int depth) =>
            depth == 0 ? "F()" : "when (" + ChainNest(depth - 1) + ") < 5 and > 0 then 1 else 1 end";
    }
}
