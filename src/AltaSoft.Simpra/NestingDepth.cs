using System.Collections.Generic;
using Antlr4.Runtime;
using Antlr4.Runtime.Tree;

namespace AltaSoft.Simpra;

/// <summary>
/// Measures the nesting depth of a parsed script and rejects one deeper than
/// <see cref="SimpraCompilerOptions.MaxNestingDepth"/>, before the recursive visitor walks it.
/// </summary>
internal static class NestingDepth
{
    /// <summary>
    /// Throws a <see cref="SimpraException"/> at the first node nested deeper than <paramref name="maxDepth"/>.
    /// The walk uses an explicit stack, so it cannot itself overflow.
    /// </summary>
    /// <param name="root">The parse tree.</param>
    /// <param name="maxDepth">The maximum nesting depth.</param>
    public static void Check(IParseTree root, int maxDepth)
    {
        var pending = new Stack<(IParseTree Node, int Depth)>();
        pending.Push((root, 0));

        while (pending.Count > 0)
        {
            var (node, depth) = pending.Pop();

            if (IsNesting(node))
            {
                depth++;
                if (depth > maxDepth)
                    throw new SimpraException((ParserRuleContext)node, $"The script is nested too deeply: more than {maxDepth} levels (SimpraCompilerOptions.MaxNestingDepth)");
            }

            for (var i = 0; i < node.ChildCount; i++)
            {
                pending.Push((node.GetChild(i), depth));
            }
        }
    }

    /// <summary>
    /// A node that opens a nesting level: one more level of recursion in the parser and the visitor.
    /// Binary operators and member access do not: a chain <c>a + b + c</c> is a loop in the parser.
    /// </summary>
    private static bool IsNesting(IParseTree node) => node is SimpraParser.ParenthesisContext
        or SimpraParser.ArrayContext
        or SimpraParser.UnaryContext
        or SimpraParser.HasValueContext
        or SimpraParser.WhenContext
        or SimpraParser.FunctionCallContext
        or SimpraParser.IndexAccessContext
        or SimpraParser.IfElseStatementContext;
}
