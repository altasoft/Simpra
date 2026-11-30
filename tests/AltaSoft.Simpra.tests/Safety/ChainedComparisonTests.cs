namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// Chained comparisons (<c>x &lt; a and &gt; b</c>): the meaning of the connective.
    /// </summary>
    public class ChainedComparisonTests
    {
        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_ChainedAnd_IsConjunction(bool async)
        {
            // Amount is 50: 50 > 10 and 50 < 100.
            Assert.True(SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), "return Amount > 10 and < 100", async));
            Assert.False(SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), "return Amount < 10 and > 40", async));
        }

        // Amount is 50. The last column is "Amount <op1> a or Amount <op2> b".
        public static IEnumerable<object[]> ChainedOr() => SafetyAssert.OnBothPaths(
            ["return Amount < 10 or > 40", true],
            ["return Amount > 60 or < 55", true],
            ["return Amount < 10 or > 60", false],
            ["return Amount <= 50 or > 99", true]);

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(ChainedOr))]
        public void Guarantee_ChainedOr_IsDisjunction(string code, bool expected, bool async)
        {
            // `x < a or > b` (SimpraParser.g4, ChainedComparison) means "x < a or x > b", as `and` means
            // "x < a and x > b". Fixed finding F27: HandleChainedComparison ignored the connective and always built
            // AndAlso, so `Amount < 10 or > 40` was false for every Amount. The `< 10 or > 60` row (false) guards
            // against a fix that makes `or` always true. Lean: Eval.lean `.chained`; corpus `chained_or`.
            Assert.Equal(expected, SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), code, async));
        }
    }
}
