namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// Assertions shared by the safety probes.
    /// </summary>
    public static class SafetyAssert
    {
        /// <summary>
        /// The exception types a script may cause (G17): <see cref="SimpraException"/> at compile time,
        /// <see cref="OverflowException"/> and <see cref="DivideByZeroException"/> at run time.
        /// </summary>
        public static readonly IReadOnlyList<Type> WhitelistedExceptions = [typeof(SimpraException), typeof(OverflowException), typeof(DivideByZeroException)];

        /// <summary>
        /// Asserts that <paramref name="action"/> either succeeds or throws exactly one of the whitelisted types.
        /// </summary>
        public static void Whitelisted(Action action)
        {
            var exception = Record.Exception(action);
            if (exception is not null)
                Assert.Contains(exception.GetType(), WhitelistedExceptions);
        }

        /// <summary>
        /// Appends <c>false</c> (sync) and <c>true</c> (async) to every theory row, so each row runs on both paths.
        /// </summary>
        public static IEnumerable<object[]> OnBothPaths(params object[][] rows) =>
            rows.SelectMany(row => new[] { false, true }.Select(async => row.Append(async).ToArray()));
    }
}
