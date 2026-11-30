using System.Linq.Expressions;
using Antlr4.Runtime;

namespace AltaSoft.Simpra.Visitor;

internal sealed partial class SimpraParserVisitor<TResult, TModel>
{
    private Expression HandleAssignment(Expression left, Expression right, ParserRuleContext context)
    {
        // Check for mutability
        if (!_compilerOptions.IsMutable && left.NodeType == ExpressionType.MemberAccess)
        {
            throw new SimpraException(context, $"Cannot mutate state of '{left}' when it's in immutable state");
        }

        var value = left.Type == right.Type ? right : ConvertToType(right, left.Type, context);

        // A property write on an object that is missing (`NullChild.Name = 'x'`) is a SimpraException at the
        // assignment's position. It was a NullReferenceException (finding F16). Reads of missing objects stay safe.
        if (left is MemberExpression { Expression: { } target } member && !target.Type.IsValueType)
        {
            var targetVariable = Expression.Variable(target.Type, "assignTarget" + _localVariableCounter++);
            var line = context.Start?.Line ?? 0;
            var column = (context.Start?.Column ?? -1) + 1;
            var error = Expression.New(
                typeof(SimpraException).GetConstructor([typeof(int), typeof(int), typeof(string)])!,
                Expression.Constant(line),
                Expression.Constant(column),
                Expression.Constant($"Cannot set '{member.Member.Name}': the object it belongs to is missing"));

            return Expression.Block(
                [targetVariable],
                Expression.Assign(targetVariable, target),
                Expression.IfThen(Expression.Equal(targetVariable, Expression.Constant(null, target.Type)), Expression.Throw(error)),
                Expression.Assign(Expression.MakeMemberAccess(targetVariable, member.Member), value));
        }

        return Expression.Assign(left, value);
    }
}
