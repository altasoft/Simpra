using AltaSoft.Simpra.Tests.Models;

namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// G12 (scope safety) and G13 (missing-value safety, cases not already in <c>NullSafetyTests</c>).
    /// </summary>
    public class ScopeTests
    {
        public static IEnumerable<object[]> ScopeErrors() => SafetyAssert.OnBothPaths(
            ["return y + 1"],
            ["let x = 1\r\nlet x = 2\r\nreturn x"],
            ["let Amount = 1\r\nreturn Amount"],
            ["let Values = 1\r\nreturn 1"]);

        public static IEnumerable<object[]> MissingValues() => SafetyAssert.OnBothPaths(
            ["return Nint1 has value", false],
            ["return Nint1 + 1 is 1", true],
            ["return Nint1 < 5", true],
            ["return NullableAmount has value", false],
            ["return NullableEnum has value", false],
            ["return NullableIntegerProperty is NullableIntegerProperty", true],
            ["return Ccy + 'x' is 'x'", true],
            ["return Transfer.Customer.Name has value", false],
            ["return Transfer.A[1] has value", false]);

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(ScopeErrors))]
        public void Guarantee_G12_ScopeErrorsAreSimpraExceptions(string code, bool async) =>
            Assert.Throws<SimpraException>(() => SafetyRunner.Compile<decimal, SafetyModel>(code, async));

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G12_LocalVariableAfterBlock(bool async)
        {
            const string code = "let x = 1\r\nif true then\r\nx = 2\r\nend\r\nreturn x";

            Assert.Equal(2m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), code, async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G12_LetInsideBlockIsProgramScoped(bool async)
        {
            // A `let` inside a block declares a program-wide variable (compile-time scope). After a branch that ran it
            // holds its value; after a branch that did not run it is the missing value. Lean: tcBlock threads the
            // declared variables through blocks.
            Assert.Equal(1m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), "if true then\r\nlet x = 1\r\nend\r\nreturn x", async));
            Assert.False(SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), "if false then\r\nlet x = 1\r\nend\r\nreturn x has value", async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(MissingValues))]
        public void Guarantee_G13_MissingValues(string code, bool expected, bool async)
        {
            var model = TestModelFactory.GetTestModel();
            model.Ccy = null;

            Assert.Equal(expected, SafetyRunner.Run<bool, TestModel>(model, code, async));
        }
    }
}
