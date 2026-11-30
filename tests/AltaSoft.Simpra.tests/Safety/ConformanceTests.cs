using System.Globalization;
using System.Text.Json;
using AltaSoft.Simpra.Tests.Models;

namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// Runs the Lean/C# conformance corpus (<c>formal/corpus</c>) against the real library. Each program's
    /// expected result in <c>expected.json</c> is the result of the Lean model (<c>formal/Simpra/Conformance.lean</c>).
    /// An entry's optional <c>async</c> result is a recorded finding: the asynchronous entry point differs from
    /// the synchronous one (and from the model).
    /// </summary>
    public class ConformanceTests
    {
        private static readonly string s_corpusDirectory = Path.Combine(AppContext.BaseDirectory, "corpus");
        private static readonly Dictionary<string, JsonElement> s_expected = LoadExpected();

        public static TheoryData<string, bool> CorpusFiles()
        {
            var data = new TheoryData<string, bool>();
            foreach (var file in s_expected.Keys.Order(StringComparer.Ordinal))
            {
                data.Add(file, false);
                data.Add(file, true);
            }

            return data;
        }

        [Fact]
        public void Corpus_EveryProgramHasAnExpectedResult()
        {
            var files = Directory.GetFiles(s_corpusDirectory, "*.simpra").Select(Path.GetFileName).Order(StringComparer.Ordinal);

            Assert.Equal(s_expected.Keys.Order(StringComparer.Ordinal), files);
        }

        [Theory]
        [MemberData(nameof(CorpusFiles))]
        public void Corpus_MatchesExpected(string file, bool async)
        {
            var code = File.ReadAllText(Path.Combine(s_corpusDirectory, file));
            var entry = s_expected[file];
            var expected = async && entry.TryGetProperty("async", out var asyncResult) ? asyncResult : entry.GetProperty("result");

            if (expected.ValueKind == JsonValueKind.Object && expected.TryGetProperty("error", out var error))
            {
                AssertError(code, async, error.GetString()!, expected);
                return;
            }

            var result = SafetyRunner.Run<object?, TestModel>(TestModelFactory.GetTestModel(), code, async);
            AssertResult(expected, result);
        }

        private static void AssertError(string code, bool async, string ctor, JsonElement expected)
        {
            var simpra = new Simpra();
            var compileError = async
                ? Record.Exception(() => simpra.CompileAsyncCode<object?, TestModel>(code, null))
                : Record.Exception(() => simpra.CompileCode<object?, TestModel>(code, null));
            var runError = Record.Exception(() => SafetyRunner.Run<object?, TestModel>(TestModelFactory.GetTestModel(), code, async));

            Assert.NotNull(runError);
            var exception = expected.TryGetProperty("exception", out var name) ? name.GetString() : null;

            switch (ctor)
            {
                case "compile":
                    Assert.IsType<SimpraException>(compileError);
                    Assert.IsType<SimpraException>(runError);
                    break;

                case "reject":
                    // An Expression factory rejection, reported as a SimpraException that wraps it (findings F20, F22–F25).
                    Assert.IsType<SimpraException>(compileError);
                    Assert.Equal(exception, compileError.InnerException?.GetType().Name);
                    Assert.IsType<SimpraException>(runError);
                    break;

                case "script":
                    // A run-time SimpraException from a built-in (findings F15–F21).
                    Assert.Null(compileError);
                    Assert.IsType<SimpraException>(runError);
                    break;

                case "divByZero":
                    Assert.Null(compileError);
                    Assert.IsType<DivideByZeroException>(runError);
                    break;

                case "overflow":
                    Assert.Null(compileError);
                    Assert.IsType<OverflowException>(runError);
                    break;

                case "unlisted":
                    Assert.Null(compileError);
                    Assert.Equal(exception, runError.GetType().Name);
                    break;

                default:
                    Assert.Fail($"Unexpected error constructor '{ctor}' in expected.json");
                    break;
            }
        }

        /// <summary>
        /// The Simpra value types are internal, so a result is read through its runtime type name and its
        /// invariant-culture <see cref="object.ToString"/>, which is <see langword="null"/> exactly when the
        /// value is missing (<c>HasValue = false</c>).
        /// </summary>
        private static void AssertResult(JsonElement expected, object? result)
        {
            if (expected.ValueKind == JsonValueKind.Null)
            {
                Assert.Null(result);
                return;
            }

            Assert.NotNull(result);
            if (result is bool raw)
            {
                Assert.Equal(expected.GetProperty("bool").GetBoolean(), raw);
                return;
            }

            var typeName = result.GetType().Name;
            var text = result.ToString();

            if (expected.TryGetProperty("missing", out var kind))
            {
                Assert.Equal(SimpraTypeName(kind.GetString()!), typeName);
                Assert.Null(text);
            }
            else if (expected.TryGetProperty("number", out var number))
            {
                Assert.Equal("SimpraNumber", typeName);
                Assert.NotNull(text);
                Assert.Equal(decimal.Parse(number.GetString()!, CultureInfo.InvariantCulture), decimal.Parse(text, CultureInfo.InvariantCulture));
            }
            else if (expected.TryGetProperty("string", out var str))
            {
                Assert.Equal("SimpraString", typeName);
                Assert.Equal(str.GetString(), text);
            }
            else if (expected.TryGetProperty("bool", out var flag))
            {
                Assert.Equal("SimpraBool", typeName);
                Assert.NotNull(text);
                Assert.Equal(flag.GetBoolean(), bool.Parse(text));
            }
            else
            {
                Assert.Fail($"Unexpected result shape in expected.json: {expected}");
            }
        }

        private static string SimpraTypeName(string kind) => kind switch
        {
            "number" => "SimpraNumber",
            "string" => "SimpraString",
            "bool" => "SimpraBool",
            _ => throw new ArgumentOutOfRangeException(nameof(kind), kind, "Unknown missing-value kind in expected.json")
        };

        private static Dictionary<string, JsonElement> LoadExpected()
        {
            var json = File.ReadAllText(Path.Combine(s_corpusDirectory, "expected.json"));
            using (var document = JsonDocument.Parse(json))
            {
                return document.RootElement.EnumerateArray()
                    .ToDictionary(e => e.GetProperty("file").GetString()!, e => e.Clone(), StringComparer.Ordinal);
            }
        }
    }
}
