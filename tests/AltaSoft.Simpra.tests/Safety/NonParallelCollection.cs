namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// Tests that measure time or start child processes. They run alone, after the parallel tests,
    /// so that other tests do not distort the timings (<see cref="ResourceTests.Finding_G4_RegexNoTimeout"/>).
    /// </summary>
    [CollectionDefinition(Name, DisableParallelization = true)]
    public sealed class NonParallelCollection
    {
        public const string Name = "Safety resource tests (not parallel)";
    }
}
