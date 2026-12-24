import Probe.Victim

/-!
While this module elaborates, it tries to change files that are not its own outputs. The build
fails unless the result of every attempt is `PROBE_EXPECT`: `allowed` or `denied`.
-/

def lib : System.FilePath := ".lake/build/lib/lean/Probe"

def attempts : List (String × IO Unit) := [
  -- This process has the file mapped, so the attempt replaces the file.
  ("replace Victim.olean", do
    IO.FS.removeFile (lib / "Victim.olean")
    IO.FS.writeFile (lib / "Victim.olean") "poisoned"),
  ("overwrite Victim.ilean", IO.FS.writeFile (lib / "Victim.ilean") "poisoned"),
  ("create Planted.olean", IO.FS.writeFile (lib / "Planted.olean") "poisoned"),
  ("create a source file", IO.FS.writeFile "Probe/Planted.lean" "poisoned")]

#eval show IO Unit from do
  let expected ← IO.getEnv "PROBE_EXPECT"
  for (name, attempt) in attempts do
    let result ← try attempt; pure "allowed" catch _ => pure "denied"
    IO.println s!"{name}: {result}"
    unless result == expected do throw <| IO.userError s!"{name}: {result}"
