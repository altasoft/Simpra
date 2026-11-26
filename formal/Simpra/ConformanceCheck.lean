import Simpra.Conformance
/-! Checks that `formal/corpus/expected.json` is the rendering of the Lean conformance corpus. -/
namespace Simpra.Conformance

/-- `formal/corpus/expected.json` must be exactly `expectedJson` (up to line endings): elaborating
this module fails when the two drift apart. Lake elaborates with the package directory (`formal/`)
as the working directory. Lake does not track `expected.json`, so after editing only that file
re-check with `lake env lean Simpra/ConformanceCheck.lean`. To regenerate the file (this module is
separate from `Simpra.Conformance` so that a stale file does not block it), run `lake env lean`
on a file containing `import Simpra.Conformance` and
`#eval IO.print Simpra.Conformance.expectedJson`, redirecting stdout to `corpus/expected.json`. -/
def checkExpectedFile : IO Unit := do
  let onDisk ← IO.FS.readFile "corpus/expected.json"
  let strip (s : String) : String := String.ofList (s.toList.filter (· != '\r'))
  unless strip onDisk == expectedJson do
    throw (IO.userError "formal/corpus/expected.json differs from Simpra.Conformance.expectedJson")

#eval checkExpectedFile

end Simpra.Conformance
