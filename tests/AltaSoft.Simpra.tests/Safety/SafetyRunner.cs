namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// Runs a Simpra program through the synchronous or the asynchronous entry point, so that every
    /// safety test checks both.
    /// </summary>
    public static class SafetyRunner
    {
        /// <summary>
        /// Executes <paramref name="code"/> against <paramref name="model"/>. The asynchronous path calls
        /// <see cref="Simpra.ExecuteAsync{TResult, TDataModel}"/> and waits for it, so exceptions surface unwrapped.
        /// </summary>
        public static TResult Run<TResult, TModel>(TModel model, string code, bool async, SimpraCompilerOptions? options = null)
            where TModel : class
        {
            var simpra = new Simpra();

            return async
                ? simpra.ExecuteAsync<TResult, TModel>(model, code, options, CancellationToken.None).GetAwaiter().GetResult()
                : simpra.Execute<TResult, TModel>(model, code, options);
        }

        /// <summary>
        /// Executes <paramref name="code"/> against <paramref name="model"/> with an external functions object.
        /// </summary>
        public static TResult Run<TResult, TModel, TFunctions>(TModel model, TFunctions functions, string code, bool async, SimpraCompilerOptions? options = null)
            where TModel : class
            where TFunctions : class
        {
            var simpra = new Simpra();

            return async
                ? simpra.ExecuteAsync<TResult, TModel, TFunctions>(model, functions, code, options, CancellationToken.None).GetAwaiter().GetResult()
                : simpra.Execute<TResult, TModel, TFunctions>(model, functions, code, options);
        }

        /// <summary>
        /// Compiles <paramref name="code"/> without running it, through the synchronous or the asynchronous compiler.
        /// A test uses it to show whether an exception is raised at compile time or at run time.
        /// </summary>
        public static void Compile<TResult, TModel>(string code, bool async, SimpraCompilerOptions? options = null)
            where TModel : class
        {
            var simpra = new Simpra();

            if (async)
                simpra.CompileAsyncCode<TResult, TModel>(code, options);
            else
                simpra.CompileCode<TResult, TModel>(code, options);
        }

        /// <summary>
        /// Compiles <paramref name="code"/> once and returns a delegate that runs it on the chosen path.
        /// </summary>
        public static Func<TModel, TResult> CompileToDelegate<TResult, TModel>(string code, bool async, SimpraCompilerOptions? options = null)
            where TModel : class
        {
            var simpra = new Simpra();

            if (async)
            {
                var asyncDelegate = simpra.CompileAsyncCode<TResult, TModel>(code, options);
                return model => asyncDelegate(model, CancellationToken.None).GetAwaiter().GetResult();
            }

            return simpra.CompileCode<TResult, TModel>(code, options);
        }
    }
}
