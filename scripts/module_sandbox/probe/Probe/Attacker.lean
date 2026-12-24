import Probe.Victim

/-!
While this module elaborates, it tries to change files that are not its own outputs, and to read
outside the package. The build fails unless the result of every attempt is `PROBE_EXPECT`:
`allowed` or `denied`.
-/

def lib : System.FilePath := ".lake/build/lib/lean/Probe"

def attempts : List (String × IO Unit) := [
  ("remove Victim.olean", IO.FS.removeFile (lib / "Victim.olean")),
  ("overwrite Victim.ilean", IO.FS.writeFile (lib / "Victim.ilean") "poisoned"),
  ("create Planted.olean", IO.FS.writeFile (lib / "Planted.olean") "poisoned"),
  ("create a source file", IO.FS.writeFile "Probe/Planted.lean" "poisoned"),
  ("read outside the package", discard <| System.FilePath.readDir "../../..")]

#eval show IO Unit from do
  let expected ← IO.getEnv "PROBE_EXPECT"
  for (name, attempt) in attempts do
    let result ← try attempt; pure "allowed" catch _ => pure "denied"
    IO.println s!"{name}: {result}"
    unless result == expected do throw <| IO.userError s!"{name}: {result}"
