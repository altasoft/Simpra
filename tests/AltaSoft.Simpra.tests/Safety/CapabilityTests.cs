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

        // Fixed finding F7: every row compiled and ran. GetType() returned the model's Type, and from there the host
        // assembly's file path was readable, with or without an external functions object.
        public static IEnumerable<object[]> ModelObjectMethodCalls() => SafetyAssert.OnBothPaths(
            ["return GetType()", false],
            ["return GetType()", true],
            ["return GetType().Assembly", false],
            ["return GetType().Assembly.Location", false],
            ["return ToString()", false],
            ["return Equals(1)", false],
            ["return get_Amount()", false]);

        public static IEnumerable<object[]> ReflectionMemberReads() => SafetyAssert.OnBothPaths(
            ["return T.Assembly"],
            ["return T.Name"],
            ["return T.Assembly.Location"]);

        // Never callable, on the model or on the functions object.
        public static IEnumerable<object[]> NeverCallable() => SafetyAssert.OnBothPaths(
            ["return GetType()"],
            ["return ToString()"],
            ["return Equals(1)"],
            ["return GetHashCode()"],
            ["return get_Amount()"],
            ["return get_Calls()"]);

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(ReflectionMemberReads))]
        public void Guarantee_G1_TypeProperty_IsNotReadable(string code, bool async)
        {
            // A property of type System.Type (or any reflection type) is not readable from a script (SimpraException at
            // compile time). Fixed finding F8: its whole public property graph was readable, e.g. the CoreLib assembly and
            // its file path. Lean: G1_capability (H1 now excludes reflection-typed members).
            Assert.Throws<SimpraException>(() => SafetyRunner.Run<object?, SafetyModel>(new SafetyModel(), code, async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G1_HostFunctionReturningType_IsRejected(bool async)
        {
            // The same rule for a host function's result: TypeOf() returns System.Type, so calling it does not compile.
            var error = Assert.Throws<SimpraException>(() => SafetyRunner.Run<object?, SafetyModel, SafetyFunctions>(new SafetyModel(), new SafetyFunctions(), "return TypeOf().Assembly", async));

            Assert.Contains("reflection", error.Message, StringComparison.Ordinal);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(ModelObjectMethodCalls))]
        public void Guarantee_G1_ModelObjectMethods_AreNotCallable(string code, bool withFunctions, bool async)
        {
            // GetType(), ToString(), Equals() and property getters of the model are not callable (SimpraException); ordinary
            // public model methods are (Guarantee_G1_OrdinaryModelMethod_IsCallable).
            // Fixed finding F7. Lean: Host.fn covers all callable names; G1_capability treats host results as roots (H1).
            var model = new SafetyModel();

            if (withFunctions)
                Assert.Throws<SimpraException>(() => SafetyRunner.Run<object?, SafetyModel, SafetyFunctions>(model, new SafetyFunctions(), code, async));
            else
                Assert.Throws<SimpraException>(() => SafetyRunner.Run<object?, SafetyModel>(model, code, async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G1_OrdinaryModelMethod_IsCallable(bool async)
        {
            // Blocking System.Object's members and accessors keeps ordinary public model methods callable.
            Assert.Equal(4m, SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), "return Double(2)", async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(NeverCallable))]
        public void Guarantee_G1_ObjectMembersAndAccessors_NeverCallable(string code, bool async)
        {
            // System.Object's members and property accessors are excluded on the model and on the functions object
            // (findings F7, F13).
            Assert.Throws<SimpraException>(() => SafetyRunner.Run<object?, SafetyModel, SafetyFunctions>(new SafetyModel(), new SafetyFunctions(), code, async));
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G11_GetHashCode_IsNotCallable(bool async)
        {
            // A script's result depends only on the model's data, so `GetHashCode()` (object identity) is not callable.
            // Fixed finding F13: it returned the model object's hash code, so two models with equal data gave different
            // results. Lean: G11_deterministic assumes a deterministic host (H1).
            Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(new SafetyModel(), "return GetHashCode()", async));
        }
    }
}
