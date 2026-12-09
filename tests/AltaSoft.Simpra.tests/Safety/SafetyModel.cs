namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// Data model for the safety probes: a property of type <see cref="System.Type"/>, null and present child
    /// objects, lists, and dictionaries.
    /// </summary>
    public sealed class SafetyModel
    {
        public Type T => typeof(string);

        public decimal Amount { get; set; } = 50;

        public SafetyChild Child { get; set; } = new() { Name = "child" };

        public SafetyChild? NullChild { get; set; }

        public List<SafetyChild> Items { get; set; } = [new() { Name = "item" }];

        public List<decimal> Values { get; set; } = [1, 2, 3];

        public List<decimal> EmptyValues { get; set; } = [];

        public List<decimal>? NullList { get; set; }

        public Dictionary<string, string> D { get; set; } = new() { ["k"] = "v" };

        public Dictionary<string, List<decimal>> DL { get; set; } = new() { ["k"] = [1] };

        public Dictionary<string, decimal> DN { get; set; } = new() { ["k"] = 1 };

        public Dictionary<string, decimal>? NullDN { get; set; }

        public SafetyValueChild? NullValueChild { get; set; }

        public string? NullStr { get; set; }

        /// <summary>
        /// An ordinary public model method; callable from a script.
        /// </summary>
        public decimal Double(decimal value) => value * 2;
    }

    /// <summary>
    /// A child object of <see cref="SafetyModel"/>.
    /// </summary>
    public sealed class SafetyChild
    {
        public string? Name { get; set; }
    }

    /// <summary>
    /// A child object with a non-nullable value-type property.
    /// </summary>
    public sealed class SafetyValueChild
    {
        public decimal Amount { get; set; }

        public decimal? NullableAmount { get; set; }
    }

    /// <summary>
    /// External functions for the safety probes. Each test uses a fresh instance, so the call counter is never shared.
    /// </summary>
    public sealed class SafetyFunctions
    {
        public int Calls { get; private set; }

        /// <summary>
        /// Returns 3 and counts the call.
        /// </summary>
        public decimal F()
        {
            Calls++;
            return 3;
        }

        /// <summary>
        /// Runs a nested, case-sensitive Simpra program from inside a host callback.
        /// </summary>
        public bool NestedRun() => new Simpra().Execute<bool, SafetyModel>(new SafetyModel(), "return 'a' is 'A'", null);

        /// <summary>
        /// A host function that returns a reflection object.
        /// </summary>
        public Type TypeOf() => typeof(string);
    }
}
