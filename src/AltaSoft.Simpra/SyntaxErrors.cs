using System.IO;
using Antlr4.Runtime;

namespace AltaSoft.Simpra;

/// <summary>
/// Turns every syntax error into a <see cref="SimpraException"/> with the line and column of the offending token,
/// instead of ANTLR's default of printing it to the console and compiling a repaired tree (finding F26).
/// </summary>
internal sealed class SyntaxErrorListener : IAntlrErrorListener<IToken>, IAntlrErrorListener<int>
{
    /// <summary>
    /// The shared instance; the listener has no state.
    /// </summary>
    public static readonly SyntaxErrorListener Instance = new();

    private SyntaxErrorListener()
    {
    }

    /// <inheritdoc />
    public void SyntaxError(TextWriter output, IRecognizer recognizer, IToken offendingSymbol, int line, int charPositionInLine, string msg, RecognitionException e)
        => throw new SimpraException(line, charPositionInLine + 1, $"Syntax error: {msg}");

    /// <inheritdoc />
    public void SyntaxError(TextWriter output, IRecognizer recognizer, int offendingSymbol, int line, int charPositionInLine, string msg, RecognitionException e)
        => throw new SimpraException(line, charPositionInLine + 1, $"Syntax error: {msg}");
}

/// <summary>
/// ANTLR's default error strategy, except that one repair is made silently: a missing <c>end</c> of a <c>when</c>
/// expression is added where the expression cannot continue. Scripts written without it worked before finding F26 was
/// fixed and mean what their authors intended. Every other error reaches <see cref="SyntaxErrorListener"/>.
/// </summary>
internal sealed class SimpraErrorStrategy : DefaultErrorStrategy
{
    /// <inheritdoc />
    protected override void ReportMissingToken(Parser recognizer)
    {
        if (recognizer.Context is SimpraParser.WhenContext && recognizer.GetExpectedTokens().Contains(SimpraParser.END))
            return;

        base.ReportMissingToken(recognizer);
    }
}
