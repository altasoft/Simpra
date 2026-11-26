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
    }
}
