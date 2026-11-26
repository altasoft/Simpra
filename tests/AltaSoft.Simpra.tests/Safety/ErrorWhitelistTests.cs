using System.Text.RegularExpressions;
using AltaSoft.Simpra.Tests.Models;

namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// G9 (failures are catchable), G15 (safe indexing), G16 (no null references), G17 (exception whitelist),
    /// G18 (safe conversions) and G19 (empty and missing aggregates).
    /// </summary>
    public class ErrorWhitelistTests
    {
        private const string MaxDecimal = "79228162514264337593543950335";

        private static readonly SimpraCompilerOptions s_mutable = new() { MutabilityOption = MutabilityOption.DefaultMutable };

        public static IEnumerable<object[]> WhitelistedFailures() => SafetyAssert.OnBothPaths(
            ["return 1 / 0", typeof(DivideByZeroException)],
            ["return 1 // 0", typeof(DivideByZeroException)],
            ["return " + MaxDecimal + " + 1", typeof(OverflowException)],
            ["return " + MaxDecimal + " * 2", typeof(OverflowException)],
            ["return number('12345678901234567890123456789012')", typeof(OverflowException)],
            ["let a = [10, 20, 30]\r\nreturn a[-" + MaxDecimal + "]", typeof(OverflowException)],
            ["return substring('abc', 99999999999, 1)", typeof(OverflowException)],
            ["return 'a' < 1", typeof(SimpraException)],
            ["return UnknownFunction(1)", typeof(SimpraException)],
            ["return length([[1], [2]] + [[3]])", typeof(SimpraException)],
            ["return length(true)", typeof(SimpraException)],
            ["return round('a')", typeof(SimpraException)]);

        public static IEnumerable<object[]> SubstringClamps() => SafetyAssert.OnBothPaths(
            ["substring('abc', 0)", "a"],
            ["substring('abc', 2)", "b"],
            ["substring('abc', 5)", ""],
            ["substring('abc', -1)", "a"],
            ["substring('abc', 2, 99)", "bc"],
            ["substring('abc', -1, 1)", "a"],
            ["substring('abc', 2147483647, 2147483647)", ""],
            ["substring('abc', 1, 2147483647)", "abc"]);

        public static IEnumerable<object[]> ListIndexReads() => SafetyAssert.OnBothPaths(
            ["a[0] has value", false],
            ["a[-1] has value", false],
            ["a[4] has value", false],
            ["a[0.5] has value", false],
            ["a[-0.5] has value", false],
            ["a[1.5] is 10", true],
            ["a[1.9] is 10", true],
            ["a[3] is 30", true]);

        public static IEnumerable<object[]> NullReads() => SafetyAssert.OnBothPaths(
            ["return NullChild.Name is NullChild.Name", true],
            ["return length(NullChild.Name) is 0", true],
            ["return NullChild.Name has value", false],
            ["return NullStr like 'a%'", false],
            ["return NullStr matches 'a'", false]);

        public static IEnumerable<object[]> CompileTimeRawExceptions() => SafetyAssert.OnBothPaths(
            ["D['a'] = 'x'\r\nreturn 1", typeof(ArgumentException), true],
            ["return not 5", typeof(InvalidOperationException), false],
            ["return -'a'", typeof(InvalidOperationException), false],
            ["return 'a' and true", typeof(InvalidOperationException), false],
            ["if 'a' then\r\nreturn 1\r\nend\r\nreturn 2", typeof(InvalidOperationException), false],
            ["return length([1, 'a'])", typeof(InvalidOperationException), false],
            ["return 'b' > 'a' and < 'c'", typeof(InvalidOperationException), false],
            ["let x = 1\r\nx = 'a'\r\nreturn 1", typeof(InvalidOperationException), false],
            ["Amount = true\r\nreturn 1", typeof(InvalidOperationException), true],
            ["let x = 1\r\nx = true\r\nreturn 1", typeof(InvalidOperationException), false],
            ["let l = [1]\r\nreturn l[true]", typeof(InvalidOperationException), false],
            ["if false then\r\nlet y = not 5\r\nend\r\nreturn 1", typeof(InvalidOperationException), false],
            ["return when true then 1 else 'a' end", typeof(ArgumentException), false],
            ["return (1 is 1) < 5", typeof(ArgumentException), false],
            ["return Amount.GetType()", typeof(ArgumentException), false],
            ["let z = set_Amount(7)\r\nreturn Amount", typeof(ArgumentException), true],
            ["let return = 1\r\nreturn 1", typeof(NullReferenceException), false],
            ["let if = 1\r\nreturn 1", typeof(NullReferenceException), false]);

        public static IEnumerable<object[]> RunTimeRawExceptions() => SafetyAssert.OnBothPaths(
            ["return round(1, 100)", typeof(ArgumentOutOfRangeException), false],
            ["return round(1.5, 100)", typeof(ArgumentOutOfRangeException), false],
            ["return round(1.5, -1)", typeof(ArgumentOutOfRangeException), false],
            ["return length('a' * -1)", typeof(ArgumentOutOfRangeException), false],
            ["return substring('abc', 2, 2147483647)", typeof(ArgumentOutOfRangeException), false],
            ["return date('9999-01-01') + date('9999-01-01')", typeof(ArgumentOutOfRangeException), false],
            ["return date('0001-01-01') - date('9999-01-01')", typeof(ArgumentOutOfRangeException), false],
            ["let a = [10, 20]\r\na[5] = 1\r\nreturn 1", typeof(ArgumentOutOfRangeException), false],
            ["let a = [10, 20]\r\na[0] = 1\r\nreturn 1", typeof(ArgumentOutOfRangeException), false],
            ["let a = [10, 20]\r\na[-1] = 1\r\nreturn 1", typeof(ArgumentOutOfRangeException), false],
            ["Values[5] = 1\r\nreturn 1", typeof(ArgumentOutOfRangeException), true],
            ["NullList[1] = 1\r\nreturn 1", typeof(ArgumentOutOfRangeException), true],
            ["let a = [1]\r\nreturn length(a / a)", typeof(InvalidOperationException), false],
            ["return D[NullStr] has value", typeof(ArgumentNullException), false],
            ["NullChild.Name = 'x'\r\nreturn 1", typeof(NullReferenceException), true]);

        public static IEnumerable<object[]> ConversionFailures() => SafetyAssert.OnBothPaths(
            ["return number('abc')"],
            ["return date('x')"]);

        public static IEnumerable<object[]> EmptyListLiterals() => SafetyAssert.OnBothPaths(
            ["return sum([])"],
            ["return [] any in [1]"],
            ["return [] all in [1]"]);

        public static IEnumerable<object[]> EmptyBlocks() => SafetyAssert.OnBothPaths(
            ["if true then\r\nelse\r\nend\r\nreturn 1"],
            ["if true then\r\nreturn 1\r\nelse\r\nend\r\nreturn 1"],
            ["if false then\r\nelse if true then\r\nend\r\nreturn 1"]);

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(WhitelistedFailures))]
        public void Guarantee_G9_G17_FailuresAreWhitelisted(string code, Type exceptionType, bool async)
        {
            Assert.Contains(exceptionType, SafetyAssert.WhitelistedExceptions);
            Assert.Throws(exceptionType, () => SafetyRunner.Run<object?, SafetyModel>(new SafetyModel(), code, async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(SubstringClamps))]
        public void Guarantee_G15_SubstringClamps(string expression, string expected, bool async)
        {
            var result = SafetyRunner.Run<string, SafetyModel>(new SafetyModel(), "return " + expression, async);

            Assert.Equal(expected, result);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(ListIndexReads))]
        public void Guarantee_G15_ListIndexReads(string expression, bool expected, bool async)
        {
            var result = SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), "let a = [10, 20, 30]\r\nreturn " + expression, async);

            Assert.Equal(expected, result);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G15_DictionaryMissingKey(bool async)
        {
            var model = TestModelFactory.GetTestModel();
            model.Countries = new Dictionary<string, string> { ["GE"] = "Georgia" };

            Assert.False(SafetyRunner.Run<bool, TestModel>(model, "return Countries['ZZ'] has value", async));
            Assert.True(SafetyRunner.Run<bool, TestModel>(model, "return Countries['GE'] is 'Georgia'", async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G15_IndexIntoNullList(bool async)
        {
            var model = TestModelFactory.GetTestModel();
            model.CustomerList = null;

            Assert.False(SafetyRunner.Run<bool, TestModel>(model, "return CustomerList[1].Name has value", async));
            Assert.False(SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), "return NullList[1] has value", async));
        }

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [InlineData(false)]
        [InlineData(true)]
        public void Finding_G16_NullParentValueTypeMember_IsPresentDefault(bool async)
        {
            // SAFE BEHAVIOUR: a member read through a null object is the missing value, so `Transfer.Amount has value`
            // is false (as for a string or nullable member). Observed: no exception, but a non-nullable value-type
            // member reads as a present default(T) (0): `has value` is true. The Lean model agrees (Task 7b):
            // G16_memberOfNull, G16_memberOfNull_hasValue (Theorems/Core.lean), G16_corpus_nullParentValueMember_present.
            var model = TestModelFactory.GetTestModel();
            model.Transfer = null;

            Assert.True(SafetyRunner.Run<bool, TestModel>(model, "return Transfer.Amount has value", async));
            Assert.Equal(0m, SafetyRunner.Run<decimal, TestModel>(model, "return Transfer.Amount", async));
            // The conformance model has Transfer present and Transfer.Customer null (corpus null_object_value_member).
            Assert.True(SafetyRunner.Run<bool, TestModel>(TestModelFactory.GetTestModel(), "return Transfer.Customer.Id has value", async));
            Assert.True(SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), "return NullValueChild.Amount has value", async));
            Assert.False(SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), "return NullValueChild.NullableAmount has value", async));
        }

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [InlineData(false)]
        [InlineData(true)]
        public void Finding_G15_MissingKeyOfValueTypeDictionary_IsPresentDefault(bool async)
        {
            // SAFE BEHAVIOUR: a missing key (or a null dictionary) reads as the missing value, so `has value` is false.
            // Observed: no exception, but for Dictionary<string, decimal> the read is a present default (0): `has value`
            // is true. The Lean model agrees (Task 7b): G15_dictRead_value (Theorems/Core.lean),
            // G15_corpus_valueDictMissingKey_present, corpus value_dict_missing_key.
            var model = new SafetyModel();

            Assert.True(SafetyRunner.Run<bool, SafetyModel>(model, "return DN['zz'] has value", async));
            Assert.Equal(0m, SafetyRunner.Run<decimal, SafetyModel>(model, "return DN['zz']", async));
            Assert.True(SafetyRunner.Run<bool, SafetyModel>(model, "return NullDN['zz'] has value", async));
            Assert.False(SafetyRunner.Run<bool, SafetyModel>(model, "return D['zz'] has value", async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G16_NullString_LengthIsZero(bool async)
        {
            var model = TestModelFactory.GetTestModel();
            model.Ccy = null;

            Assert.Equal(0m, SafetyRunner.Run<decimal, TestModel>(model, "return length(Ccy)", async));
            Assert.False(SafetyRunner.Run<bool, TestModel>(model, "return Ccy in ['USD']", async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G16_NullListElement_HasNoValue(bool async)
        {
            var model = TestModelFactory.GetTestModel();
            model.CustomerList = [null!];

            Assert.False(SafetyRunner.Run<bool, TestModel>(model, "return CustomerList[1].Name has value", async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(NullReads))]
        public void Guarantee_G16_NullChildAndString(string code, bool expected, bool async) =>
            Assert.Equal(expected, SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), code, async));

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G16_AppendToNullList(bool async)
        {
            // No exception. The append goes to a copy of the (missing) list and is lost: see Finding_G2_ModelListWriteSilentlyDropped.
            var model = new SafetyModel();

            var result = SafetyRunner.Run<decimal, SafetyModel>(model, "NullList += 4\r\nreturn length(NullList)", async, s_mutable);

            Assert.Equal(0m, result);
            Assert.Null(model.NullList);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G19_EmptyAndMissingAggregates(bool async)
        {
            Assert.Equal(0m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), "return sum(EmptyValues)", async));
            Assert.Equal(0m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), "return sum(Values - Values)", async));
            Assert.False(SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), "return EmptyValues any in [1]", async));
            Assert.True(SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), "return EmptyValues all in [1]", async));
            Assert.False(SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), "return NullList any in [1]", async));
            Assert.True(SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), "return NullList all in [1]", async));
            Assert.Equal(0m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), "return length(NullList)", async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G17_ListDivisionInUnreachedBranch_DoesNotThrow(bool async)
        {
            const string code = "let a = [1]\r\nif false then\r\nlet b = a / a\r\nend\r\nreturn 1";
            const string literalCode = "if false then\r\nlet b = [1] / [1]\r\nend\r\nreturn 1";

            Assert.Equal(1m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), code, async));
            Assert.Equal(1m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), literalCode, async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G19_LengthOfObjectList_IsSimpraException(bool async)
        {
            // `length` is not defined on a list of objects, whether the list is null or not: a compile-time
            // SimpraException ("Function 'length(SimpraList`2)' not found"), which is whitelisted.
            var model = TestModelFactory.GetTestModel();
            model.CustomerList = null;

            Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, TestModel>(model, "return length(CustomerList)", async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G9_SelfAssignOfLiteral_IsNoOp(bool async) =>
            Assert.Equal(1m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), "return 1 += 2", async));

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [MemberData(nameof(CompileTimeRawExceptions))]
        public void Finding_G17_CompileTimeRawExceptions(string code, Type exceptionType, bool mutable, bool async)
        {
            // SAFE BEHAVIOUR: a type error is reported as SimpraException at compile time, never as a raw
            // InvalidOperationException/ArgumentException from the Expression factories.
            var options = mutable ? s_mutable : null;

            Assert.Throws(exceptionType, () => SafetyRunner.Compile<object?, SafetyModel>(code, async, options));
        }

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [MemberData(nameof(RunTimeRawExceptions))]
        public void Finding_G17_RunTimeRawExceptions(string code, Type exceptionType, bool mutable, bool async)
        {
            // SAFE BEHAVIOUR: the program fails with SimpraException (or a documented whitelisted error), or yields a
            // missing value; never ArgumentOutOfRangeException, InvalidOperationException, ArgumentNullException or
            // NullReferenceException from the runtime.
            var options = mutable ? s_mutable : null;

            SafetyRunner.Compile<object?, SafetyModel>(code, async, options);
            Assert.Throws(exceptionType, () => SafetyRunner.Run<object?, SafetyModel>(new SafetyModel(), code, async, options));
        }

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [InlineData(false)]
        [InlineData(true)]
        public void Finding_G17_InvalidRegex_ThrowsRegexParseException(bool async)
        {
            // SAFE BEHAVIOUR: an invalid pattern is a SimpraException (or false), not RegexParseException.
            const string code = "return 'abc' matches '['";

            SafetyRunner.Compile<bool, SafetyModel>(code, async);
            Assert.Throws<RegexParseException>(() => SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), code, async));
        }

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [MemberData(nameof(ConversionFailures))]
        public void Finding_G18_ConversionFailure_ThrowsFormatException(string code, bool async)
        {
            // SAFE BEHAVIOUR: an unparsable string converts to a missing value or a SimpraException, not FormatException.
            SafetyRunner.Compile<object?, SafetyModel>(code, async);
            Assert.Throws<FormatException>(() => SafetyRunner.Run<object?, SafetyModel>(new SafetyModel(), code, async));
        }

        // SAFE BEHAVIOUR: `[]` is an empty list (sum 0, any in false, all in true), or a SimpraException.
        [Theory]
        [Trait("Category", "SafetyFinding")]
        [MemberData(nameof(EmptyListLiterals))]
        public void Finding_G19_EmptyListLiteral_ThrowsInvalidOperationException(string code, bool async) =>
            Assert.Throws<InvalidOperationException>(() => SafetyRunner.Compile<object?, SafetyModel>(code, async));

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [MemberData(nameof(EmptyBlocks))]
        public void Finding_G17_EmptyBlock_AsyncOnlyArgumentOutOfRange(string code, bool async)
        {
            // SAFE BEHAVIOUR: an empty block compiles on both paths (as it does synchronously) and the program returns 1.
            if (async)
                Assert.Throws<ArgumentOutOfRangeException>(() => SafetyRunner.Compile<decimal, SafetyModel>(code, true));
            else
                Assert.Equal(1m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), code, false));
        }
    }
}
