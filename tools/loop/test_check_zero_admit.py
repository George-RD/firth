#!/usr/bin/env python3
"""The source scan of the zero-admit check refuses each proof escape hatch by
name, and passes clean source. The environment audit needs Lean; its planted
modules run inside `check_zero_admit.py` itself on every CI run."""
import contextlib
import io
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_zero_admit

CHECK = Path(__file__).resolve().parent / "check_zero_admit.py"

# Builds, and passes the environment audit, though `oneTwo` is false: it writes a
# constant whose cached data says it has no universe parameter, and the kernel
# trusts that. `cantor`, `small0` and `small1` are ordinary proofs. Only the scan
# stops it.
FORGED = """\
import Lean
open Lean

def Small.{u} : Prop := ∃ (T : Type) (f : Sort u → T), ∀ a b, f a = f b → a = b
theorem small0 : Small.{0} := ⟨Prop, id, fun _ _ h => h⟩
theorem cantor {S : Type} (f : (S → Prop) → S) (inj : ∀ a b, f a = f b → a = b) : False := by
  let d : S → Prop := fun s => ∃ p, f p = s ∧ ¬ p s
  have key : d (f d) ↔ ¬ d (f d) :=
    ⟨fun ⟨p, e, n⟩ => inj p d e ▸ n, fun n => ⟨d, rfl, n⟩⟩
  exact (fun h => key.1 h h) (key.2 fun h => key.1 h h)
open Classical in
theorem small1 : ¬ Small.{1} := by
  intro ⟨T, f, inj⟩
  let g : T → Type := fun t => if h : ∃ A, f A = t then h.choose else Unit
  have gf (A : Type) : g (f A) = A := by
    have h : ∃ B, f B = f A := ⟨A, rfl⟩
    simp only [g, dif_pos h]
    exact inj _ _ h.choose_spec
  let S := (t : T) × g t
  refine cantor (S := S) (fun p => ⟨f (S → Prop), cast (gf _).symm p⟩) ?_
  intro a b h
  have := eq_of_heq (Sigma.mk.inj h).2
  exact eq_of_heq ((cast_heq _ a).symm.trans ((heq_of_eq this).trans (cast_heq _ b)))

inductive Mirror
  | bvar (i : Nat) (data : UInt64) | fvar (i : Name) (data : UInt64)
  | mvar (i : Name) (data : UInt64) | sort (u : Level) (data : UInt64)
  | const (n : Name) (us : List Level) (data : UInt64)
run_cmd Elab.Command.liftCoreM do
  let small := mkConst ``Small [.param `u]
  let data : UInt64 := small.data
  let forged : Expr := unsafe unsafeCast
    (Mirror.const ``Small [.param `u] (data &&& ~~~((1 : UInt64) <<< 43)))
  let bridge := .lam `h small (.bvar 0) .default
  addDecl (.thmDecl
    { name := `bridge, levelParams := [`u], type := .forallE `h small forged .default, value := bridge })
  let all := mkApp (mkConst `bridge [.zero]) (mkConst ``small0)
  addDecl (.thmDecl { name := `allSmall, levelParams := [`u], type := small, value := all })
theorem oneTwo : (1 : Nat) = 2 := (small1 allSmall.{1}).elim
"""


def run_on(source: str) -> subprocess.CompletedProcess:
    with tempfile.TemporaryDirectory() as root:
        (Path(root) / "src").mkdir()
        (Path(root) / "src" / "Planted.lean").write_text(source)
        return subprocess.run([sys.executable, str(CHECK), "--source-only"], cwd=root,
                              capture_output=True, text=True)


class ZeroAdmitTests(unittest.TestCase):
    def test_clean_source_passes(self):
        result = run_on("theorem ok : 1 + 1 = 2 := by decide\n")
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_each_escape_hatch_fails(self):
        planted = {
            "sorry": "theorem t : 1 = 2 := by sorry\n",
            "admit": "theorem t : 1 = 2 := by admit\n",
            "axiom": "axiom bad : 1 = 2\n",
            "native_decide": "theorem t : 2 ^ 10 = 1024 := by native_decide\n",
            "skipKernelTC": "set_option debug.skipKernelTC true in theorem t : 1 = 2 := by decide +kernel\n",
            "unsafe": "unsafe def f : False := f\n",
            "unsafeCast": "def g : Nat := h unsafeCast\n",
            "implemented_by": "@[implemented_by g] def f : Nat := 0\n",
            "extern": "@[extern \"f\"] opaque f : Nat\n",
        }
        for name, source in planted.items():
            with self.subTest(name=name):
                result = run_on(source)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("Planted.lean:1:", result.stdout)

    def test_forged_expression_fails(self):
        result = run_on(FORGED)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("unsafe unsafeCast", result.stdout)

    def test_symbolic_link_fails(self):
        for target in ("Planted.lean", "extra"):
            with self.subTest(target=target), tempfile.TemporaryDirectory() as root:
                (Path(root) / "src").mkdir()
                (Path(root) / "extra").mkdir()
                clean = "theorem ok : 1 = 1 := rfl\n"
                (Path(root) / "extra" / "Hidden.lean").write_text(clean)
                (Path(root) / "Planted.lean").write_text(clean)
                (Path(root) / "src" / "Link").symlink_to(Path(root) / target)
                result = subprocess.run([sys.executable, str(CHECK), "--source-only"], cwd=root,
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("src/Link: is a symbolic link", result.stdout)

    def test_identifiers_containing_a_hatch_pass(self):
        # `sorryAx` in prose names the constant; `decide` is not `native_decide`.
        result = run_on("-- refuses sorryAx\ntheorem t : 3 = 3 := by decide\n")
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_a_killed_audit_says_so(self):
        # The machine kills an audit it lacks the memory for, and that one prints nothing.
        with tempfile.TemporaryDirectory() as root:
            killed = Path(root) / "killed"
            killed.write_text("#!/bin/sh\nkill -9 $$\n")
            killed.chmod(0o755)
            output = io.StringIO()
            with mock.patch.object(check_zero_admit, "AUDIT", killed), \
                    contextlib.redirect_stdout(output), self.assertRaises(SystemExit) as stopped:
                check_zero_admit.audit(["Some.Module"], root)
        self.assertEqual(stopped.exception.code, 1)
        self.assertIn("the audit of Some.Module was killed by signal 9", output.getvalue())

    def test_unknown_arguments_are_refused(self):
        result = subprocess.run([sys.executable, str(CHECK), "--skip-audit"],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 2, result.stdout)


if __name__ == "__main__":
    unittest.main()
