import Simpra.Host

open Simpra

#guard (Err.overflow != Err.divByZero)
#guard (Err.badConversion "f" != Err.badConversion "g")
#guard (Err.hostThrew "x" != Err.regexTimeout)
#guard (Err.compile "m" == Err.compile "m")

#guard Host.sample.prop 0 "Amount" == some (Value.num (some 50))
#guard Host.sample.prop 0 "Values" == some (Value.list (some 0))
#guard Host.sample.prop 0 "Secret" == none
#guard Host.sample.prop 1 "Amount" == none
#guard Heap.sample.lists 0 == [Value.num (some 1), Value.num (some 2), Value.num (some 3)]
#guard Heap.sample.lists 1 == []
#guard (match Host.sample.regex "a" "a" true with | .ok b => b | .error _ => true) == false
#guard (match Host.sample.fn "f" [] with | .error (.hostThrew _) => true | _ => false)

#guard Effect.readProp 0 "A" == Effect.readProp 0 "A"
#guard Effect.regexCall != Effect.hostCall "f"
#guard ({ caseSensitive := true, mutability := .immutable : Opts }).mutability == Mutability.immutable
