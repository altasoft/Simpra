using System;
using System.Diagnostics;
using System.Linq.Expressions;
using System.Threading;
using System.Threading.Tasks;
using AltaSoft.Simpra.Async.Expressions;
using AltaSoft.Simpra.Visitor;
using Antlr4.Runtime;

namespace AltaSoft.Simpra;
/// <summary>
/// Entry point for compiling and executing Simpra DSL code with support for synchronous and asynchronous evaluation,
/// external function injection, and customizable compiler options.
/// </summary>
public class Simpra
{
    private const string RootParameterName = "_m";
    private const string ExternalFunctionsParameterName = "_f";

    /// <summary>
    /// Executes the Simpra code synchronously using the specified data model and compiler options.
    /// </summary>
    public TResult Execute<TResult, TDataModel>(TDataModel model, string simpraCode, SimpraCompilerOptions? compilerOptions)
        where TDataModel : class
    {
        var @delegate = CompileCode<TResult, TDataModel>(simpraCode, compilerOptions);
        return @delegate(model);
    }
    /// <summary>
    /// Executes the Simpra code asynchronously using the specified data model and compiler options.
    /// </summary>
    public Task<TResult> ExecuteAsync<TResult, TDataModel>(TDataModel model, string simpraCode, SimpraCompilerOptions? compilerOptions, CancellationToken cancellationToken)
        where TDataModel : class
    {
        var @delegate = CompileAsyncCode<TResult, TDataModel>(simpraCode, compilerOptions);
        return @delegate(model, cancellationToken);
    }
    /// <summary>
    /// Executes the Simpra code synchronously using the specified data model, external functions, and compiler options.
    /// </summary>
    public TResult Execute<TResult, TDataModel, TExternalFunctions>(TDataModel model, TExternalFunctions externalFunctions, string simpraCode, SimpraCompilerOptions? compilerOptions = default)
        where TDataModel : class
        where TExternalFunctions : class
    {
        var @delegate = CompileCode<TResult, TDataModel, TExternalFunctions>(simpraCode, compilerOptions);
        return @delegate(model, externalFunctions);
    }

    /// <summary>
    /// Executes the Simpra code asynchronously using the specified data model, external functions, and compiler options.
    /// </summary>
    public Task<TResult> ExecuteAsync<TResult, TDataModel, TExternalFunctions>(TDataModel model, TExternalFunctions externalFunctions, string simpraCode, SimpraCompilerOptions? compilerOptions = default, CancellationToken cancellationToken = default)
       where TDataModel : class
       where TExternalFunctions : class
    {
        var @delegate = CompileAsyncCode<TResult, TDataModel, TExternalFunctions>(simpraCode, compilerOptions);
        return @delegate(model, externalFunctions, cancellationToken);
    }
    /// <summary>
    /// Compiles Simpra code into a delegate for synchronous execution using the specified data model and compiler options.
    /// </summary>
    public Func<TDataModel, TResult> CompileCode<TResult, TDataModel>(string simpraCode, SimpraCompilerOptions? compilerOptions)
        where TDataModel : class
    {
        return Guarded(() =>
        {
            var expression = Generate<TResult, TDataModel>(simpraCode, compilerOptions, null, out var rootParameter, out _, out var _);

            var lambda = Expression.Lambda<Func<TDataModel, TResult>>(expression, rootParameter);

            return lambda.Compile();
        });
    }
    /// <summary>
    /// Compiles Simpra code into a delegate for synchronous execution using the specified data model, external functions, and compiler options.
    /// </summary>
    public Func<TDataModel, TExternalFunctions, TResult> CompileCode<TResult, TDataModel, TExternalFunctions>(string simpraCode, SimpraCompilerOptions? compilerOptions)
        where TDataModel : class
        where TExternalFunctions : class
    {
        return Guarded(() =>
        {
            var expression = Generate<TResult, TDataModel>(simpraCode, compilerOptions, typeof(TExternalFunctions), out var rootParameter, out var externalFunctionsParameter, out var _);

            Debug.Assert(externalFunctionsParameter is not null);

            var lambda = Expression.Lambda<Func<TDataModel, TExternalFunctions, TResult>>(expression, rootParameter, externalFunctionsParameter);

            return lambda.Compile();
        });
    }
    /// <summary>
    /// Compiles Simpra code into a delegate for asynchronous execution using the specified data model and compiler options.
    /// </summary>
    public Func<TDataModel, CancellationToken, Task<TResult>> CompileAsyncCode<TResult, TDataModel>(string simpraCode, SimpraCompilerOptions? compilerOptions)
        where TDataModel : class
    {
        return Guarded(() =>
        {
            var expression = Generate<TResult, TDataModel>(simpraCode, compilerOptions, null, out var rootParameter, out _, out var cancellationTokenParam);

            var lambda = AsyncExpression.AsyncLambda<Func<TDataModel, CancellationToken, Task<TResult>>>(expression, rootParameter, cancellationTokenParam);

            return lambda.Compile();
        });
    }
    /// <summary>
    /// Compiles Simpra code into a delegate for asynchronous execution using the specified data model, external functions, and compiler options.
    /// </summary>
    public Func<TDataModel, TExternalFunctions, CancellationToken, Task<TResult>> CompileAsyncCode<TResult, TDataModel, TExternalFunctions>(string simpraCode, SimpraCompilerOptions? compilerOptions)
        where TDataModel : class
        where TExternalFunctions : class
    {
        return Guarded(() =>
        {
            var expression = Generate<TResult, TDataModel>(simpraCode, compilerOptions, typeof(TExternalFunctions), out var rootParameter, out var externalFunctionsParameter, out var cancellationTokenParam);

            var lambda = AsyncExpression.AsyncLambda<Func<TDataModel, TExternalFunctions, CancellationToken, Task<TResult>>>(expression, rootParameter, externalFunctionsParameter!, cancellationTokenParam);

            return lambda.Compile();
        });
    }

    /// <summary>
    /// Runs a compilation step and reports a stack that is too small for the script (the parser, the visitor and the
    /// expression rewriters are recursive) as a <see cref="SimpraException"/>. The recursive steps call
    /// <see cref="System.Runtime.CompilerServices.RuntimeHelpers.EnsureSufficientExecutionStack"/>, which throws
    /// <see cref="InsufficientExecutionStackException"/> before the stack overflows, so the process survives.
    /// </summary>
    private static T Guarded<T>(Func<T> compile)
    {
        try
        {
            return compile();
        }
        catch (InsufficientExecutionStackException e)
        {
            throw new SimpraException("The script is too deeply nested or too long to compile", e);
        }
        catch (Exception e) when (e is not SimpraException)
        {
            // Any other compile-time failure (an expression rewriter, Expression.Lambda or Compile) is a script error.
            // No host code runs while compiling, so this cannot hide a host exception (H1).
            throw new SimpraException($"The script could not be compiled. {e.GetType().Name}: {e.Message}", e);
        }
    }

#if DEBUG
    // For testing
    public Expression Generate<TResult, TDataModel>(string simpraCode, SimpraCompilerOptions? compilerOptions, Type externalFunctionsType)
        where TDataModel : class
    {
        return Generate<TResult, TDataModel>(simpraCode, compilerOptions, externalFunctionsType, out _, out _, out _);
    }
#endif

    private static Expression Generate<TResult, TDataModel>(
        string simpraCode,
        SimpraCompilerOptions? compilerOptions,
        Type? externalFunctionsType,
        out ParameterExpression rootParameter,
        out ParameterExpression? externalFunctionsParameter,
        out ParameterExpression cancellationTokenParam)
        where TDataModel : class
    {
        var expression = Parse<TResult, TDataModel>(simpraCode, compilerOptions, externalFunctionsType,
            out rootParameter, out externalFunctionsParameter, out cancellationTokenParam);

        while (expression.CanReduce)
        {
            expression = expression.Reduce();
        }
        return expression;
    }

    private static Expression Parse<TResult, TDataModel>(string simpraCode, SimpraCompilerOptions? compilerOptions,
        Type? externalFunctionsType,
        out ParameterExpression rootParameter, out ParameterExpression? externalFunctionsParameter, out ParameterExpression cancellationTokenParam)
        where TDataModel : class
    {
        rootParameter = Expression.Parameter(typeof(TDataModel), RootParameterName);
        externalFunctionsParameter = externalFunctionsType is null ? null : Expression.Parameter(externalFunctionsType, ExternalFunctionsParameterName);
        cancellationTokenParam = Expression.Parameter(typeof(CancellationToken), "cancellationToken");

        var tree = ParseProgram(simpraCode);
        NestingDepth.Check(tree, compilerOptions?.MaxNestingDepth ?? SimpraCompilerOptions.DefaultMaxNestingDepth);

        var visitor = new SimpraParserVisitor<TResult, TDataModel>(compilerOptions, rootParameter, externalFunctionsParameter, cancellationTokenParam);
        try
        {
            return visitor.Visit(tree);
        }
        catch (Exception e) when (e is not SimpraException and not InsufficientExecutionStackException && visitor.CurrentContext is { } context)
        {
            // A compile-time error that the visitor did not report itself: usually an Expression factory rejecting a type
            // (`not 5`: InvalidOperationException, `when true then 1 else 'a' end`: ArgumentException), or a null left
            // by the parser's error repair. It is reported at the innermost node being visited (findings F20, F22–F25).
            throw new SimpraException(context, $"{e.GetType().Name}: {e.Message}", e);
        }
    }

    /// <summary>
    /// Parses in two stages (ANTLR's recommended strategy). Stage 1 uses SLL prediction, which decides each choice from
    /// a short lookahead, and gives up at the first syntax error. If it succeeds, its tree is the one full LL prediction
    /// would build. Only when it fails does stage 2 re-parse with full LL prediction, which reports a syntax error as a
    /// <see cref="SimpraException"/> (finding F26; only a missing <c>end</c> of a <c>when</c> is added silently, see
    /// <see cref="SimpraErrorStrategy"/>).
    /// Full LL takes about cubic time on nested <c>if</c> blocks (finding F28: 400 levels took a minute), because
    /// <c>extraIf: ELSE? IF …</c> makes a bare <c>if</c> after a block ambiguous. SLL avoids that for most scripts, but
    /// ordinary conditions such as <c>a &gt; 1 and b</c> (which could start a chained comparison) need stage 2, so an
    /// absurdly deep nested script with such conditions is still slow (accepted: 30 levels take milliseconds).
    /// </summary>
    private static SimpraParser.ProgramContext ParseProgram(string simpraCode)
    {
        var lexer = new SimpraLexer(new AntlrInputStream(simpraCode));
        lexer.RemoveErrorListeners();
        lexer.AddErrorListener(SyntaxErrorListener.Instance);
        var tokens = new CommonTokenStream(lexer);
        var parser = new SimpraParser(tokens);

        parser.Interpreter.PredictionMode = Antlr4.Runtime.Atn.PredictionMode.SLL;
        parser.RemoveErrorListeners();
        parser.ErrorHandler = new BailErrorStrategy();

        try
        {
            return parser.program();
        }
        catch (Antlr4.Runtime.Misc.ParseCanceledException)
        {
            tokens.Seek(0);
            parser.Reset();
            parser.AddErrorListener(SyntaxErrorListener.Instance);
            parser.ErrorHandler = new SimpraErrorStrategy();
            parser.Interpreter.PredictionMode = Antlr4.Runtime.Atn.PredictionMode.LL;
            return parser.program();
        }
    }
}
