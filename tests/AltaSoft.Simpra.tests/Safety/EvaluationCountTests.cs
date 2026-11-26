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
        [Trait("Category", "SafetyFinding")]
        [InlineData(1, 2, false)]
        [InlineData(1, 2, true)]
        [InlineData(2, 4, false)]
        [InlineData(2, 4, true)]
        [InlineData(3, 8, false)]
        [InlineData(3, 8, true)]
        public void Finding_G5_ChainedComparison_EvaluatesLeftOperandTwice(int depth, int expectedCalls, bool async)
        {
            // SAFE BEHAVIOUR: `x < 5 and > 0` evaluates `x` once, so `F()` runs once per occurrence in the source
            // whatever the nesting depth. Lean: G5_cex_chained (chainNest).
            var functions = new SafetyFunctions();

            var result = SafetyRunner.Run<decimal, SafetyModel, SafetyFunctions>(new SafetyModel(), functions, "return " + ChainNest(depth), async);

            Assert.Equal(1m, result);
            Assert.Equal(expectedCalls, functions.Calls);
        }

        /// <summary>
        /// <c>chainNest 0 = F()</c>, <c>chainNest (n+1) = when (chainNest n) &lt; 5 and &gt; 0 then 1 else 1 end</c>.
        /// </summary>
        private static string ChainNest(int depth) =>
            depth == 0 ? "F()" : "when (" + ChainNest(depth - 1) + ") < 5 and > 0 then 1 else 1 end";
    }
}
