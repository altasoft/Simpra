using AltaSoft.Simpra.Tests.Models;

namespace AltaSoft.Simpra.Tests.Safety
{
    /// <summary>
    /// G2 (the model is unchanged without mutability) and G3 (<c>$mutable on</c> is rejected under <c>Immutable</c>).
    /// </summary>
    public class ImmutabilityTests
    {
        private static readonly SimpraCompilerOptions s_immutable = new() { MutabilityOption = MutabilityOption.Immutable };
        private static readonly SimpraCompilerOptions s_defaultImmutable = new() { MutabilityOption = MutabilityOption.DefaultImmutable };
        private static readonly SimpraCompilerOptions s_mutable = new() { MutabilityOption = MutabilityOption.DefaultMutable };

        public static IEnumerable<object[]> RejectedWrites() => SafetyAssert.OnBothPaths(
            ["Amount = 1\r\nreturn 1", "immutable"],
            ["Amount = 1\r\nreturn 1", "defaultImmutable"],
            ["Child.Name = 'x'\r\nreturn 1", "immutable"],
            ["Child.Name = 'x'\r\nreturn 1", "defaultImmutable"],
            ["Items[1].Name = 'x'\r\nreturn 1", "immutable"],
            ["Items[1].Name = 'x'\r\nreturn 1", "defaultImmutable"],
            ["let c = Child\r\nc.Name = 'x'\r\nreturn 1", "immutable"],
            ["let c = Child\r\nc.Name = 'x'\r\nreturn 1", "defaultImmutable"],
            ["let l = Items\r\nl[1].Name = 'x'\r\nreturn 1", "immutable"],
            ["DL['k'] += 4\r\nreturn 1", "immutable"],
            ["DL['k'] += 4\r\nreturn 1", "mutable"],
            ["set_Amount(7)\r\nreturn Amount", "mutable"]);

        // G3: at the top level, and in an `if` branch that never runs (the check is at compile time).
        public static IEnumerable<object[]> MutableOnScripts() => SafetyAssert.OnBothPaths(
            ["$mutable on\r\nAmount = 1\r\nreturn Amount"],
            ["if false then\r\n$mutable on\r\nend\r\nAmount = 1\r\nreturn Amount"]);

        public static IEnumerable<object[]> LocalListCopies() => SafetyAssert.OnBothPaths(
            ["let l = Values\r\nl += 4\r\nreturn length(l)", "immutable", 4m],
            ["let l = Values\r\nl += 4\r\nreturn length(l)", "defaultImmutable", 4m],
            ["let l = Values\r\nl[1] = 9\r\nreturn l[1]", "immutable", 9m],
            ["let l = Values\r\nl[1] = 9\r\nreturn l[1]", "defaultImmutable", 9m]);

        public static IEnumerable<object[]> DroppedModelListWrites() => SafetyAssert.OnBothPaths(
            ["Values[1] = 9\r\nreturn Values[1]", "immutable", 1m],
            ["Values[1] = 9\r\nreturn Values[1]", "defaultImmutable", 1m],
            ["Values[1] = 9\r\nreturn Values[1]", "mutable", 1m],
            ["Values += 4\r\nreturn length(Values)", "immutable", 3m],
            ["Values += 4\r\nreturn length(Values)", "defaultImmutable", 3m],
            ["Values += 4\r\nreturn length(Values)", "mutable", 3m],
            ["Values -= 1\r\nreturn length(Values)", "immutable", 3m]);

        public static IEnumerable<object[]> ModelListWrites() => SafetyAssert.OnBothPaths(
            ["Values[1] = 9\r\nreturn 1", "immutable"],
            ["Values[1] = 9\r\nreturn 1", "defaultImmutable"],
            ["Values += 4\r\nreturn 1", "immutable"],
            ["Values += 4\r\nreturn 1", "defaultImmutable"],
            ["Values -= 1\r\nreturn 1", "immutable"],
            ["let l = Values\r\nl += 4\r\nreturn 1", "immutable"]);

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(RejectedWrites))]
        public void Guarantee_G2_ModelWriteRejected_ModelUnchanged(string code, string mutability, bool async)
        {
            var model = new SafetyModel();

            Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(model, code, async, Options(mutability)));
            AssertUnchanged(model);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(LocalListCopies))]
        public void Guarantee_G2_LocalCopyOfModelList_ModelUnchanged(string code, string mutability, decimal expected, bool async)
        {
            var model = new SafetyModel();

            var result = SafetyRunner.Run<decimal, SafetyModel>(model, code, async, Options(mutability));

            Assert.Equal(expected, result);
            AssertUnchanged(model);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G2_LocalCopyOfObjectList_ModelUnchanged(bool async)
        {
            var model = new SafetyModel();

            var result = SafetyRunner.Run<bool, SafetyModel>(model, "let l = Items\r\nl += NullChild\r\nreturn l[2].Name has value", async);

            Assert.False(result);
            AssertUnchanged(model);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [InlineData(false)]
        [InlineData(true)]
        public void Guarantee_G2_TestModelCustomerListUnchanged(bool async)
        {
            var model = TestModelFactory.GetTestModel();
            model.CustomerList = [new() { Id = 1, Name = "a" }];

            var result = SafetyRunner.Run<string, TestModel>(model, "let l = CustomerList\r\nl += CustomerList\r\nreturn l[2].Name", async);

            Assert.Equal("a", result);
            Assert.Single(model.CustomerList);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(ModelListWrites))]
        public void Guarantee_G2_ModelListWrite_ModelUnchanged(string code, string mutability, bool async)
        {
            // G2 holds for list writes: the model's list is never modified (see Finding_G2_ModelListWriteSilentlyDropped
            // for why the write is still a finding).
            var model = new SafetyModel();
            var values = model.Values;

            SafetyRunner.Run<decimal, SafetyModel>(model, code, async, Options(mutability));

            Assert.Same(values, model.Values);
            AssertUnchanged(model);
        }

        [Theory]
        [Trait("Category", "SafetyFinding")]
        [MemberData(nameof(DroppedModelListWrites))]
        public void Finding_G2_ModelListWriteSilentlyDropped(string code, string mutability, decimal expected, bool async)
        {
            // SAFE BEHAVIOUR: an index write or `+=`/`-=` on a model list property is rejected with SimpraException
            // under Immutable/DefaultImmutable (as a scalar property write is), and under DefaultMutable it is either
            // applied or rejected. Observed: accepted under every option, applied to a fresh copy of the list, and lost;
            // reading the property again returns the old value. The model is unchanged, so G2 itself holds.
            var model = new SafetyModel();

            var result = SafetyRunner.Run<decimal, SafetyModel>(model, code, async, Options(mutability));

            Assert.Equal(expected, result);
            AssertUnchanged(model);
        }

        [Theory]
        [Trait("Category", "SafetyGuarantee")]
        [MemberData(nameof(MutableOnScripts))]
        public void Guarantee_G3_MutableOnRejectedUnderImmutable(string code, bool async)
        {
            // Immutable is also the default option, so the second call checks the default.
            // The message is asserted so that a parse error in the script cannot pass for the rejection.
            var model = new SafetyModel();

            var explicitImmutable = Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(model, code, async, s_immutable));
            var defaultOptions = Assert.Throws<SimpraException>(() => SafetyRunner.Run<decimal, SafetyModel>(model, code, async));

            Assert.Contains("Cannot enable mutable state", explicitImmutable.Message, StringComparison.Ordinal);
            Assert.Contains("Cannot enable mutable state", defaultOptions.Message, StringComparison.Ordinal);
            AssertUnchanged(model);
        }

        private static SimpraCompilerOptions Options(string mutability) => mutability switch
        {
            "immutable" => s_immutable,
            "defaultImmutable" => s_defaultImmutable,
            "mutable" => s_mutable,
            _ => throw new ArgumentOutOfRangeException(nameof(mutability), mutability, "Unknown mutability")
        };

        private static void AssertUnchanged(SafetyModel model)
        {
            var fresh = new SafetyModel();

            Assert.Equal(fresh.Amount, model.Amount);
            Assert.Equal(fresh.Values, model.Values);
            Assert.Equal(fresh.Child.Name, model.Child.Name);
            Assert.Equal(fresh.Items.Select(i => i.Name), model.Items.Select(i => i.Name));
            Assert.Equal(fresh.DL["k"], model.DL["k"]);
            Assert.Null(model.NullList);
        }
    }
}
