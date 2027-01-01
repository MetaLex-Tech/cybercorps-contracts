"""Replay Lean-generated vectors against the checkout in a disposable local EVM."""

import os
import re
import shutil
import subprocess
from collections import defaultdict
from pathlib import Path
from tempfile import TemporaryDirectory

if __package__:
    from .catalog import HERE, ROOT, check_sources, compiler, require
else:
    from catalog import HERE, ROOT, check_sources, compiler, require

# Test name -> exact number of vectors and 32-byte words per vector.
SHAPES = {
    "fee": (468, 6),
    "balance": (2250, 6),
    "reduce": (620, 7),
    "role": (891, 6),
    "switch": (104, 11),
    "vault": (207, 11),
    "trade": (62, 11),
    "quote": (302, 10),
    "round": (36, 6),
    "minimum": (18, 7),
    "payment": (1276, 14),
    "pooled": (23, 14),
    "tracker": (127, 20),
    "scrip": (223, 16),
    "tally": (116, 9),
    "layers": (216, 9),
    "series": (896, 15),
    "cert": (96, 6),
    "safo": (512, 12),
    "split": (81, 7),
}


def word(n):
    require(0 <= n < 2**256, "Word out of range")
    return n.to_bytes(32, "big")


def pack(text, dest):
    rows = defaultdict(list)
    for line in text.splitlines():
        require(line.strip(), "Empty vector")
        name, *values = line.split()
        require(all(x.isascii() and x.isdecimal() for x in values), "Expected unsigned decimal words")
        require(name in SHAPES and len(values) == SHAPES[name][1], "Unexpected vector: " + line)
        rows[name].append(b"".join(word(int(x)) for x in values))
    for name, (n, _) in SHAPES.items():
        require(len(rows[name]) == n, "Unexpected vector count for " + name)
        # ABI encoding of a single argument of type uint256[width][].
        (dest / (name + ".bin")).write_bytes(word(32) + word(n) + b"".join(rows[name]))
        print(f"{name}: {n} vectors", flush=True)


def check_results(output):
    special = {"role": "Roles", "switch": "SwitchSequence", "vault": "VaultSequence", "safo": "SAFO"}
    expected = {"testLean" + special.get(name, name.capitalize()) for name in SHAPES}
    passed = re.findall(r"^\[PASS\] (testLean\w+)\(\)", output, re.MULTILINE)
    require(
        set(passed) == expected and len(passed) == len(expected),
        "Expected exactly one passing Foundry test per vector set. Check " + str(set(passed) ^ expected),
    )


def main():
    check_sources()
    subprocess.run(["lake", "build", "Cyber"], cwd=HERE, check=True)
    vectors = subprocess.check_output(["lake", "env", "lean", "--run", "Vectors.lean"], cwd=HERE, text=True)
    with TemporaryDirectory() as temp:
        work = Path(temp)
        res = work / "test" / "res"
        res.mkdir(parents=True)
        pack(vectors, res)
        # No project secrets, fork configuration, RPC endpoints, broadcasts or broadcast scripts.
        (work / "foundry.toml").write_text(
            '[profile.default]\nsrc = "only"\nlibs = ["dependencies"]\n'
            "optimizer = true\noptimizer_runs = 15\nvia_ir = true\nisolate = false\n"
            'fs_permissions = [{access = "read", path = "./test/res"}]\n'
        )
        (work / "only").mkdir()
        for name in ["dependencies", "src"]:
            shutil.copytree(
                ROOT / name,
                work / name,
                ignore=shutil.ignore_patterns(".git", "node_modules", "out", "cache", ".env*"),
            )
        shutil.copyfile(ROOT / "remappings.txt", work / "remappings.txt")
        for path in [
            "test/DealManagerSecondaryTradeTest.t.sol",
            "test/RoundManagerTest.t.sol",
            "test/HolderLimitTracker.t.sol",
            "test/CyberCertPrinterTest.t.sol",
            "test/mock/MockTransferHook.sol",
            "test/PaymentAgreementFinalizer.t.sol",
            "test/mock/MockERC20.sol",
            "test/IssuanceManagerTest.t.sol",
            "test/libs/CyberAgreementUtils.sol",
            "test/libs/SafeTestLib.sol",
            "test/libs/OfferorAgreementSigner.sol",
            "script/interfaces/ILegacyFactory.sol",
            "script/libs/DeploymentConstants.sol",
        ]:
            (work / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / path, work / path)
        for path in HERE.glob("Compare*.t.sol"):
            shutil.copyfile(path, work / "test" / path.name)
        env = {k: os.environ[k] for k in ["HOME", "PATH"]}
        result = subprocess.run(
            [
                "forge",
                "test",
                "--offline",
                "--threads",
                "2",
                "--use",
                compiler(),
                "--match-path",
                "test/Compare*.t.sol",
                "--match-test",
                "^testLean",
                "-vv",
            ],
            cwd=work,
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            check=False,
        )
        print(result.stdout)
        result.check_returncode()
        check_results(result.stdout)
        print("Matched", sum(n for n, _ in SHAPES.values()), "Lean vectors.")


if __name__ == "__main__":
    main()
