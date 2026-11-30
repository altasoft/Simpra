namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// G9: the parser reports syntax errors as exceptions, never on the console (finding F26). Redirecting the console
    /// affects the whole process, so these tests run alone.
    /// </summary>
    [Collection(NonParallelCollection.Name)]
    public class SyntaxErrorConsoleTests
    {
        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData("return 1 += 2", false)]
        [InlineData("return 1 += 2", true)]
        [InlineData("return when 1 > 0 then 'big' else 'small'", false)]
        [InlineData("return when 1 > 0 then 'big' else 'small'", true)]
        public void Guarantee_G9_Parser_WritesNothingToConsole(string code, bool async)
        {
            var originalOut = Console.Out;
            var originalError = Console.Error;
            var captured = new StringWriter();
            Console.SetOut(captured);
            Console.SetError(captured);
            try
            {
                Record.Exception(() => SafetyRunner.Compile<object?, SafetyModel>(code, async));
            }
            finally
            {
                Console.SetOut(originalOut);
                Console.SetError(originalError);
            }

            Assert.Equal(string.Empty, captured.ToString());
        }
    }
}
