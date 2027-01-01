"""Regression tests for the source, proof and replay checks. No network or chain access."""

import re
import subprocess
import unittest
from collections import defaultdict
from copy import deepcopy
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

if __package__:
    from . import catalog, compare, fee_ast, layer_ast, quote_ast, vault_ast
else:
    import catalog
    import compare
    import fee_ast
    import layer_ast
    import quote_ast
    import vault_ast


def named(scope, name):
    (node,) = [n for n in scope["nodes"] if n.get("name") == name]
    return node


def descendants(n):
    if isinstance(n, dict):
        yield n
        for v in n.values():
            yield from descendants(v)
    if isinstance(n, list):
        for v in n:
            yield from descendants(v)


class Catalogue(unittest.TestCase):
    def test_proposals_stay_separate(self):
        register = (catalog.ROOT / "specs/protocol-assumptions.md").read_text()
        guide = (catalog.HERE / "README.md").read_text()
        proposed = re.findall(r"^### ([A-Z]+-\d+)\n\n\*\*.* · Proposed\*\*$", register, re.MULTILINE)
        invariants = re.findall(
            r"^### ([A-Z]+-\d+)\n\n\*\*.* · Invariant · .* · Proposed\*\*$", register, re.MULTILINE
        )
        links = re.findall(
            r"^\| \[([A-Z]+-\d+)\]\(\.\./specs/protocol-assumptions\.md#([a-z]+-\d+)\)", guide, re.MULTILINE
        )
        self.assertEqual((len(proposed), len(invariants)), (39, 11), "Review the proposed rules in the guide")
        self.assertCountEqual(links, [(key, key.lower()) for key in invariants])
        self.assertFalse(set(proposed).intersection(row[0] for row in catalog.read_rows()))

    def test_bad_rows(self):
        row = "| ENT-01 | Step | Rule | Example.name | Module.checked |"
        cases = [
            row + "\n" + row,
            row.replace("01", "02"),
            row.replace("Step", "Invalid"),
            row.replace("Rule", ""),
            row.replace("checked", "missing?"),
            row.replace("Module.checked", "Module.checked Module.checked"),
            row[:-1],
            "# empty",
        ]
        with TemporaryDirectory() as temp:
            root = Path(temp)
            path = root / "test.md"
            path.write_text(row)
            self.assertEqual(next(catalog.read_rows(root))[0], "ENT-01")
            for text in cases:
                with self.subTest(text=text), self.assertRaises(SystemExit):
                    path.write_text(text)
                    list(catalog.read_rows(root))

    def test_bodies_and_references(self):
        def body(name, category, *links):
            return catalog.Body(Path("Example.sol"), 1, "Example." + name, category, frozenset(links))

        bodies = {
            0: body("f", "write", 1),
            1: body("helper", "internal", 0),
            2: body("other", "internal"),
            3: body("getter", "read"),
            4: body("f", "write"),
        }
        mapped = defaultdict(list, {"Example.f": ["ENT-01"], "Example.getter": ["ENT-02"]})
        self.assertEqual(
            catalog.classify(bodies, mapped), {0: "direct", 1: "linked", 2: "other", 3: "direct", 4: "direct"}
        )
        for missing in mapped:
            with self.subTest(missing=missing), self.assertRaisesRegex(SystemExit, missing):
                catalog.classify(bodies, {k: v for k, v in mapped.items() if k != missing})

    def test_wrong_digest_blocks_reindex(self):
        with (
            patch.object(catalog, "parse_sources", return_value=([], {}, "changed")),
            self.assertRaisesRegex(SystemExit, "dependency changed"),
        ):
            catalog.check_sources()


class Translation(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        _, cls.sources, _ = catalog.check_sources()
        subprocess.run(["lake", "build", "Cyber"], cwd=catalog.HERE, check=True)

    def copy_sources(self, path):
        return {**self.sources, path: deepcopy(self.sources[path])}

    def lean(self, code):
        with TemporaryDirectory() as temp:
            file = Path(temp) / "Check.lean"
            file.write_text(code)
            return subprocess.run(
                ["lake", "env", "lean", str(file)],
                cwd=catalog.HERE,
                capture_output=True,
                text=True,
                check=False,
            )

    def test_wrong_fee_has_a_different_result(self):
        # Mutate a typed constant in memory. The production proof would no
        # longer establish equivalence. Lean checks a distinguishing input.
        ast = deepcopy(self.sources["src/PaymentAgreementFinalizer.sol"]["ast"])
        value = named(named(ast, "PaymentAgreementFinalizer"), "BASIS_POINTS")["value"]
        value.update(value="20000", typeDescriptions={"typeString": "int_const 20000"})
        mutant = fee_ast.extract(ast)
        self.assertNotEqual(mutant, fee_ast.TARGET.read_text())
        code = mutant.replace("import Cyber.Checked", "import Cyber").replace(
            "Cyber.Checked.payment", "variant"
        )
        code += """
example : let t : Cyber.Fees.Terms := ⟨10000,100,1000,1,2⟩
          Cyber.Checked.run variant t ≠ Cyber.Fees.computeFee t := by decide
"""
        result = self.lean(code)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_fee_rejects_unchecked_or_rebound_writes(self):
        for change in ["body", "binding", "type"]:
            with self.subTest(change=change), self.assertRaises(ValueError):
                ast = deepcopy(self.sources["src/PaymentAgreementFinalizer.sol"]["ast"])
                fn = named(named(ast, "PaymentAgreementFinalizer"), "computeFee")
                if change == "body":
                    fn["body"]["nodeType"] = "UncheckedBlock"
                elif change == "binding":
                    fn["body"]["statements"][1]["expression"]["leftHandSide"]["referencedDeclaration"] = 0
                else:
                    fn["parameters"]["parameters"][1]["typeDescriptions"]["typeString"] = "uint8"
                fee_ast.extract(ast)

    def test_vault_rejects_wrong_math_library(self):
        src = self.copy_sources(vault_ast.VAULT)
        access = next(n for n in descendants(src[vault_ast.VAULT]) if n.get("memberName") == "mulDiv")
        access["expression"]["referencedDeclaration"] = 0
        with self.assertRaisesRegex(ValueError, "Math binding"):
            vault_ast.render(src)

    def test_vault_changed_output_order(self):
        src = self.copy_sources(vault_ast.VAULT)
        lib = vault_ast.library(src, vault_ast.VAULT, "ProportionalVaultMath")
        named(lib, "reduce")["returnParameters"]["parameters"].reverse()
        self.assertNotEqual(vault_ast.render(src), vault_ast.TARGET.read_text())

    def test_vault_rejects_unchecked_branch(self):
        src = self.copy_sources(vault_ast.VAULT)
        lib = vault_ast.library(src, vault_ast.VAULT, "ProportionalVaultMath")
        named(lib, "balance")["body"]["statements"][0]["nodeType"] = "UncheckedBlock"
        with self.assertRaises(ValueError):
            vault_ast.render(src)

    def test_share_overwrite_priority(self):
        path = layer_ast.EXT + "ShareCertDataLayerLib.sol"
        src = self.copy_sources(path)
        lib = named(src[path]["ast"], "ShareCertDataLayerLib")
        ret = named(lib, "_deriveContributors")["body"]["statements"][1]["trueBody"]["expression"]
        ret["components"][0]["value"] = "true"
        self.assertNotEqual(layer_ast.render(src), layer_ast.TARGET.read_text())

    def test_safo_guard_and_type(self):
        path = layer_ast.EXT + "SAFOExtension.sol"
        src = self.copy_sources(path)
        fn = named(named(src[path]["ast"], "SAFOExtension"), "_validate")
        fn["body"]["statements"][1]["condition"]["operator"] = ">="
        self.assertNotEqual(layer_ast.render(src), layer_ast.TARGET.read_text())
        fn["parameters"]["parameters"][0]["typeName"]["referencedDeclaration"] = 0
        with self.assertRaisesRegex(ValueError, "struct argument"):
            layer_ast.render(src)

    def test_quote_refuses_wrong_field_or_threshold_call(self):
        for kind in ("field", "call"):
            with self.subTest(kind=kind):
                src = self.copy_sources(quote_ast.SOURCE)
                lib = vault_ast.library(src, quote_ast.SOURCE, "SecondaryTradeStorage")
                body = named(lib, "_acceptOffer")["body"]["statements"]
                if kind == "field":
                    body[7]["initialValue"]["leftExpression"]["referencedDeclaration"] = 0
                else:
                    body[12]["trueBody"]["statements"][3]["expression"]["expression"][
                        "referencedDeclaration"
                    ] = 0
                with self.assertRaisesRegex(ValueError, "binding"):
                    quote_ast.render(src)

    def test_quote_minimum_boundary(self):
        src = self.copy_sources(quote_ast.SOURCE)
        lib = vault_ast.library(src, quote_ast.SOURCE, "SecondaryTradeStorage")
        body = named(lib, "_checkMinTradeThreshold")["body"]["statements"]
        body[1]["condition"]["rightExpression"]["operator"] = ">"
        self.assertNotEqual(quote_ast.render(src), quote_ast.TARGET.read_text())

    def test_lean_rejects_missing_non_theorem_unproved_and_assumed(self):
        cases = [
            ("", "Expected theorem"),
            ("def Cyber.Test.probe : Nat := 0", "Expected theorem"),
            ("theorem Cyber.Test.probe : False := by sorry", "sorryAx"),
            (
                "axiom externalAssumption : False\ntheorem Cyber.Test.probe : False := externalAssumption",
                "externalAssumption",
            ),
        ]
        for decl, want in cases:
            with self.subTest(decl=decl):
                code = catalog.proof_script({"Test.probe"}).replace("run_cmd do", decl + "\nrun_cmd do")
                result = self.lean(code)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(want, result.stdout + result.stderr)


class Replay(unittest.TestCase):
    def test_vector_shape_and_bounds(self):
        with TemporaryDirectory() as temp, patch.object(compare, "SHAPES", {"fee": (1, 2)}):
            root = Path(temp)
            for bad in [
                "",
                "other 1 2",
                "fee 0",
                "fee 0 0 0",
                "fee -1 3",
                "fee 0 1\nfee 0 1",
                f"fee {2**256} 1",
            ]:
                with self.subTest(bad=bad), self.assertRaises(SystemExit):
                    compare.pack(bad, root)
            compare.pack(f"fee 0 {2**256 - 1}", root)
            self.assertEqual(
                (root / "fee.bin").read_bytes(),
                b"".join(n.to_bytes(32, "big") for n in (32, 1, 0, 2**256 - 1)),
            )

    def test_no_missing_or_duplicate_suites(self):
        good = "[PASS] testLeanFee()\n[PASS] testLeanRoles()\n"
        with patch.object(compare, "SHAPES", {"fee": (1, 1), "role": (1, 1)}):
            compare.check_results(good)
            for bad in [good.replace("Roles", "Fee"), good + good, good.replace("Roles", "Extra"), ""]:
                with self.subTest(bad=bad), self.assertRaises(SystemExit):
                    compare.check_results(bad)


if __name__ == "__main__":
    unittest.main()
