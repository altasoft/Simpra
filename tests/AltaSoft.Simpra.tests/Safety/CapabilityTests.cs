namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// G1 (capability confinement): a script reaches only the model, the external functions object and the built-ins.
    /// </summary>
    public class CapabilityTests
    {
        public static IEnumerable<object[]> UnresolvedFunctions() => SafetyAssert.OnBothPaths(
            ["return MemberwiseClone()"],
            ["return Finalize()"],
            ["return UnknownFunction()"]);

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(UnresolvedFunctions))]
        public void Guarantee_G1_NonPublicAndUnknownFunctionsRejected(string code, bool async) =>
            Assert.Throws<SimpraException>(() => SafetyRunner.Run<object?, SafetyModel, SafetyFunctions>(new SafetyModel(), new SafetyFunctions(), code, async));

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [InlineData(false)]
        [InlineData(true)]
        public void Finding_G1_TypePropertyExposesReflection(bool async)
        {
            // SAFE BEHAVIOUR: a property of type System.Type (or any reflection type) is not readable from a script
            // (SimpraException at compile time). Observed: its whole public property graph is readable, e.g. the
            // assembly and its file path (H1 exposure: the host declared the property).
            var model = new SafetyModel();

            Assert.Same(typeof(string).Assembly, SafetyRunner.Run<object?, SafetyModel>(model, "return T.Assembly", async));
            Assert.Equal("String", SafetyRunner.Run<string, SafetyModel>(model, "return T.Name", async));
            Assert.Equal(typeof(string).Assembly.Location, SafetyRunner.Run<string, SafetyModel>(model, "return T.Assembly.Location", async));
        }

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [InlineData(false)]
        [InlineData(true)]
        public void Finding_G1_ModelObjectMethodsAreCallable(bool async)
        {
            // SAFE BEHAVIOUR: `f(args)` resolves only to the external functions object and the built-ins; GetType(),
            // ToString(), Equals() and property getters of the model are not callable (SimpraException).
            // Observed: functions are looked up on the model type first (public instance and static methods, including
            // System.Object's), so GetType() returns the model's Type, and from there the assembly and its file path
            // are readable, with or without an external functions object.
            var model = new SafetyModel();

            Assert.Same(typeof(SafetyModel), SafetyRunner.Run<object?, SafetyModel>(model, "return GetType()", async));
            Assert.Same(typeof(SafetyModel), SafetyRunner.Run<object?, SafetyModel, SafetyFunctions>(model, new SafetyFunctions(), "return GetType()", async));
            Assert.Same(typeof(SafetyModel).Assembly, SafetyRunner.Run<object?, SafetyModel>(model, "return GetType().Assembly", async));
            Assert.Equal(typeof(SafetyModel).Assembly.Location, SafetyRunner.Run<string, SafetyModel>(model, "return GetType().Assembly.Location", async));
            Assert.Equal(typeof(SafetyModel).FullName, SafetyRunner.Run<string, SafetyModel>(model, "return ToString()", async));
            Assert.False(SafetyRunner.Run<bool, SafetyModel>(model, "return Equals(1)", async));
            Assert.Equal(50m, SafetyRunner.Run<decimal, SafetyModel>(model, "return get_Amount()", async));
        }

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [InlineData(false)]
        [InlineData(true)]
        public void Finding_G11_GetHashCodeDependsOnObjectIdentity(bool async)
        {
            // SAFE BEHAVIOUR: a script's result depends only on the model's data. Observed: `GetHashCode()` resolves to
            // the model's object.GetHashCode, so the result depends on object identity: two models with equal data give
            // each its own (run-dependent) hash code.
            var first = new SafetyModel();
            var second = new SafetyModel();

            Assert.Equal((decimal)first.GetHashCode(), SafetyRunner.Run<decimal, SafetyModel>(first, "return GetHashCode()", async));
            Assert.Equal((decimal)second.GetHashCode(), SafetyRunner.Run<decimal, SafetyModel>(second, "return GetHashCode()", async));
        }
    }
}
