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
            ["return number('abc')", "number: 'abc' is not a number"],
            ["return date('x')", "date: 'x' is not a date"],
            ["return when number('abc') < 1000 then 'approve' else 'reject' end", "number: 'abc' is not a number"]);

        public static IEnumerable<object[]> EmptyListLiterals() => SafetyAssert.OnBothPaths(
            ["return sum([])", 0m],
            ["return [] any in [1]", false],
            ["return [] all in [1]", true]);

        // Every row printed an ANTLR "line x:y" error to the console and was compiled from a repaired tree.
        // `set_Amount(7)` as a statement is also a syntax error, but its repaired tree already fails with a
        // SimpraException, so it is not evidence and is not listed (ImmutabilityTests.RejectedWrites still runs it).
        public static IEnumerable<object[]> SyntaxErrors() => SafetyAssert.OnBothPaths(
            ["return 1 += 2"],
            ["let return = 1\r\nreturn 1"],
            ["let if = 1\r\nreturn 1"],
            ["return Amount.GetType()"],
            ["return (1 + 2"],
            ["return when true 1 else 2 end"],
            ["if true then\r\nreturn 1"],
            // The `end` closes the `when`, so the `if` has none. ANTLR used to add it at the end of the script, moving
            // `return x` into the `if` block.
            ["let x = 0\r\nif false then\r\nx = when true then 1 else 2\r\nend\r\nreturn x"],
            // A `when` without `end` inside an `if` block: ANTLR's prediction gave up at the first `if` and parsed the
            // whole script as empty, so it returned null.
            ["if true then\r\nlet x = when false then 'a' else 'b'\r\nreturn x\r\nend\r\nreturn 'c'"]);

        public static IEnumerable<object[]> MissingWhenEnd() => SafetyAssert.OnBothPaths(
            ["return when 1 > 0 then 'big' else 'small'", "big"],
            ["let x = when 1 > 0 then 'big' else 'small'\r\nreturn x + '!'", "big!"],
            ["return when true then when false then 'a' else 'b' else 'c'", "b"]);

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
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G16_NullParentValueTypeMember_IsDefault(bool async)
        {
            // Intended (owner decision, 2026-11-27): a non-nullable value-type member read through a null object is
            // default(T) (0, false, DateTime.MinValue) and `has value` is true; nullable and reference members are missing.
            // Lean: G16_memberOfNull, G16_memberOfNull_hasValue (Theorems/Core.lean), G16_corpus_nullParentValueMember_present.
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
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G15_MissingKeyOfValueTypeDictionary_IsDefault(bool async)
        {
            // Intended (same rule as G16, owner decision 2026-11-27): a missing key or a null dictionary of a value type
            // reads as default(T) (0) and `has value` is true; for a reference-type value it is missing.
            // Lean: G15_dictRead_value (Theorems/Core.lean), G15_corpus_valueDictMissingKey_present, corpus value_dict_missing_key.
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
            // No NullReferenceException. An append to a model list is rejected at compile time (it would go to a copy and be
            // lost; fixed finding F10, see Guarantee_G2_ModelListWrite_IsRejected), and the model is unchanged.
            var model = new SafetyModel();

            Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(model, "NullList += 4\r\nreturn length(NullList)", async, s_mutable));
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
        [MemberData(nameof(SyntaxErrors))]
        public void Guarantee_G9_SyntaxError_IsRejectedWithSimpraException(string code, bool async)
        {
            // A script that does not match the grammar is rejected at compile time with a SimpraException. Fixed finding
            // F26: ANTLR printed the error to the console, repaired the tree and the repaired program was compiled
            // (`return 1 += 2` dropped `+= 2` and returned 1). Outside the Lean model (H3).
            Assert.Throws<SimpraException>(() => SafetyRunner.Compile<object?, SafetyModel>(code, async, s_mutable));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G9_SyntaxError_ReportsPosition(bool async)
        {
            var exception = Assert.Throws<SimpraException>(() => SafetyRunner.Compile<object?, SafetyModel>("let a = 1\r\nreturn 1 += 2", async, s_mutable));

            Assert.Equal(2, exception.Line);
            Assert.Equal(10, exception.Column);
            Assert.Contains("'+='", exception.Message);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(MissingWhenEnd))]
        public void Guarantee_G9_MissingEndOfWhen_IsAccepted(string code, string expected, bool async)
        {
            // The one repair kept for compatibility (F26): a `when` expression without its `end`. The `end` is added
            // where the expression cannot continue, which is what the author meant.
            Assert.Equal(expected, SafetyRunner.Run<string, SafetyModel>(new SafetyModel(), code, async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(CompileTimeRawExceptions))]
        public void Guarantee_G17_CompileTimeError_IsSimpraException(string code, Type observed, bool mutable, bool async)
        {
            // A type error is reported as SimpraException at compile time, never as a raw exception from the Expression
            // factories. Fixed findings F20, F22–F25: the visitor wraps them (with the node's position); `observed` is the
            // raw type C# threw before.
            // Lean: Err.reject in typecheck (Typecheck.lean).
            var options = mutable ? s_mutable : null;

            var exception = Record.Exception(() => SafetyRunner.Compile<object?, SafetyModel>(code, async, options));

            Assert.False(exception is not null && exception.GetType() == observed, $"Still the raw {observed.Name}: {exception?.Message}");
            Assert.IsType<SimpraException>(exception);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(RunTimeRawExceptions))]
        public void Guarantee_G17_RunTimeError_IsWhitelisted(string code, Type observed, bool mutable, bool async)
        {
            // The program fails with SimpraException (or a documented whitelisted error), or yields a missing value; never a
            // raw exception from the runtime. Fixed findings F15–F18; `observed` is the raw type C# threw before.
            // Lean: execAssign, callFn, binOp (Eval.lean), checkTicks (Prims.lean); KnownUnlisted.
            // Compile and run are recorded together, so a fix that rejects the program at compile time also passes.
            var options = mutable ? s_mutable : null;

            var exception = Record.Exception(() => SafetyRunner.Run<object?, SafetyModel>(new SafetyModel(), code, async, options));

            Assert.False(exception is not null && exception.GetType() == observed, $"Still the raw {observed.Name}: {exception?.Message}");
            SafetyAssert.Whitelisted(() =>
            {
                if (exception is not null)
                    throw exception;
            });
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G17_InvalidRegex_IsSimpraException(bool async)
        {
            // An invalid pattern is a SimpraException. Fixed finding F21: it was RegexParseException at run time.
            // Lean: Host.fnConforms (regex errors).
            const string code = "return 'abc' matches '['";

            var exception = Record.Exception(() => SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), code, async));

            Assert.IsNotType<RegexParseException>(exception);
            if (exception is not null)
                Assert.IsType<SimpraException>(exception);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(ConversionFailures))]
        public void Guarantee_G18_ConversionFailure_IsSimpraException(string code, string message, bool async)
        {
            // An unparsable string is a run-time SimpraException naming the text. Fixed finding F19: it was
            // FormatException; a missing value (2026-11-27 to 2026-11-30) was rejected by the owner because a missing number
            // compares as 0, so `when number('abc') < 1000 then 'approve'` approved invalid input.
            // Lean: G18_number, G18_date.
            var exception = Assert.Throws<SimpraException>(() => SafetyRunner.Run<object?, SafetyModel>(new SafetyModel(), code, async));

            Assert.Contains(message, exception.Message, StringComparison.Ordinal);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(EmptyListLiterals))]
        public void Guarantee_G19_EmptyListLiteral_IsSimpraException(string code, object expected, bool async)
        {
            // `[]` is an empty list (sum 0, any in false, all in true), or a SimpraException. It is still rejected at compile
            // time, now as a SimpraException (fixed finding F20: it was InvalidOperationException).
            // Lean: G19_sum docstring; `.list []` rejected in Static.lean.
            // The result type is taken from the expected value: Run<object?> would return SimpraNumber/SimpraBool.
            object? result = null;

            var exception = Record.Exception(() => result = expected is bool
                ? SafetyRunner.Run<bool, SafetyModel>(new SafetyModel(), code, async)
                : SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), code, async));

            if (exception is not null)
                Assert.IsType<SimpraException>(exception);
            else
                Assert.Equal(expected, result);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G15_G18_RunTimeFixes_ExactResults(bool async)
        {
            // The exact result of each run-time fix (findings F15–F19), beyond "no raw exception".
            var model = new SafetyModel();

            Assert.Equal("bc", SafetyRunner.Run<string, SafetyModel>(model, "return substring('abc', 2, 2147483647)", async));
            Assert.Equal(0m, SafetyRunner.Run<decimal, SafetyModel>(model, "return length('a' * -1)", async));
            Assert.False(SafetyRunner.Run<bool, SafetyModel>(model, "return number(NullStr) has value", async));
            Assert.False(SafetyRunner.Run<bool, SafetyModel>(model, "return date(NullStr) has value", async));
            Assert.False(SafetyRunner.Run<bool, SafetyModel>(model, "return D[NullStr] has value", async));
            Assert.Throws<OverflowException>(() => SafetyRunner.Run<object?, SafetyModel>(model, "return date('9999-01-01') + date('9999-01-01')", async));
            Assert.Throws<OverflowException>(() => SafetyRunner.Run<object?, SafetyModel>(model, "return number('12345678901234567890123456789012')", async));
            Assert.Contains("between 0 and 28", Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(model, "return round(1.5, 100)", async)).Message, StringComparison.Ordinal);
            Assert.Contains("outside the list", Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(model, "let a = [10, 20]\r\na[5] = 1\r\nreturn 1", async)).Message, StringComparison.Ordinal);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G16_WriteThroughMissingObject_HasPosition(bool async)
        {
            // Fixed finding F16: `NullChild.Name = 'x'` threw NullReferenceException. Now a SimpraException at the assignment.
            var error = Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), "let x = 1\r\nNullChild.Name = 'x'\r\nreturn 1", async, s_mutable));

            Assert.Equal(2, error.Line);
            Assert.Contains("'Name'", error.Message, StringComparison.Ordinal);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G17_CompileTimeError_HasPosition(bool async)
        {
            // The wrapped compile-time error points at the offending expression (fixed finding F22).
            var error = Assert.Throws<SimpraException>(() => SafetyRunner.Compile<decimal, SafetyModel>("let x = 1\r\nreturn not 5", async));

            Assert.Equal(2, error.Line);
            Assert.IsType<InvalidOperationException>(error.InnerException);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(EmptyBlocks))]
        public void Guarantee_H4_EmptyBlock_ReturnsOneOnBothPaths(string code, bool async)
        {
            // An empty block compiles on both paths and the program returns 1. Fixed finding F14: async failed to compile
            // with ArgumentOutOfRangeException (Async/Expressions/Optimizer.cs), so the two paths disagreed.
            // Outside the Lean model (H4); corpus `if_empty_blocks.simpra`.
            Assert.Equal(1m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), code, async));
        }
    }
}
