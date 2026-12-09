using System.Runtime.CompilerServices;
using Antlr4.Runtime;

// The generated SimpraParser is in the global namespace, so this part is too.
/// <summary>
/// Stack check for the generated parser (kept out of the generated <c>SimpraParser.cs</c>). The parser is recursive
/// descent: every nested parenthesis, unary operator or <c>when</c> is another rule call on the stack. Before each rule
/// is entered, <see cref="RuntimeHelpers.EnsureSufficientExecutionStack"/> throws a catchable
/// <see cref="System.InsufficientExecutionStackException"/> when the stack is nearly full, instead of letting the
/// process die with a stack overflow. <see cref="AltaSoft.Simpra.Simpra"/> turns it into a <see cref="AltaSoft.Simpra.SimpraException"/>.
/// </summary>
internal partial class SimpraParser
{
    /// <inheritdoc />
    public override void EnterRule(ParserRuleContext localctx, int state, int ruleIndex)
    {
        RuntimeHelpers.EnsureSufficientExecutionStack();
        base.EnterRule(localctx, state, ruleIndex);
    }

    /// <inheritdoc />
    public override void EnterRecursionRule(ParserRuleContext localctx, int state, int ruleIndex, int precedence)
    {
        RuntimeHelpers.EnsureSufficientExecutionStack();
        base.EnterRecursionRule(localctx, state, ruleIndex, precedence);
    }
}
