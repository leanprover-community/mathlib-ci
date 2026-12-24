import Probe.Victim

/-!
This module puts a symbolic link in the place of one of its outputs, so its build in the sandbox
must fail.
-/

#eval show IO Unit from do
  let target := (← IO.currentDir) / ".lake/build/lib/lean/Probe/Victim.olean"
  for dir in ← System.FilePath.readDir ".lake/module-sandbox" do
    let link := dir.path / "Symlinker.olean.server"
    let _ ← IO.Process.run { cmd := "ln", args := #["-s", target.toString, link.toString] }
