"""Compare v5 proxy storage, library structs and selectors with the working tree.

Run from a checkout with the pinned dependencies. Uses local solc and reads the
baseline from git without changing the checkout. This does not check live state.
"""
import argparse
import io
import json
from pathlib import Path
import subprocess
import tarfile

ROOT = Path(__file__).resolve().parents[1]
BASE = "a0e5f8985c7db39ca855b776830be55d1cdb976d"
PROXIES = ("CyberCorp", "CyberCorpFactory", "PumpCorpFactory", "IssuanceManager",
           "LedgerEntryToken", "DealManager", "RoundManager")
STRUCTS = {
    "DealManagerStorage": "DealManagerData",
    "IssuanceManagerStorage": "IssuanceManagerData",
    "LedgerEntryTokenStorage": "CyberCertStorage",
    "RoundManagerStorage": "RoundManagerData",
    "SecondaryTradeStorage": "SecondaryTradeData",
}


def run(*args, data=None):
    return subprocess.run(args, cwd=ROOT, input=data, stdout=subprocess.PIPE, check=True).stdout


def sources(revision):
    if revision is None:
        return {f.relative_to(ROOT).as_posix(): {"content": f.read_text(encoding="utf-8")}
                for f in (ROOT / "src").rglob("*.sol")}
    commit = run("git", "rev-parse", "--verify", "--end-of-options", revision + "^{commit}").decode().strip()
    archive = run("git", "archive", "--format=tar", commit, "src")
    with tarfile.open(fileobj=io.BytesIO(archive)) as tree:
        return {f.name: {"content": tree.extractfile(f).read().decode("utf-8")}
                for f in tree if f.isfile() and f.name.endswith(".sol")}


def compile_layout(solc, revision, remappings):
    units = sources(revision)
    imports = [f'import {{{lib}}} from "src/storage/{lib}.sol";' for lib in STRUCTS]
    fields = [f"{lib}.{kind} private field{i};" for i, (lib, kind) in enumerate(STRUCTS.items())]
    units["Layouts.sol"] = {"content": "\n".join([
        "pragma solidity 0.8.28;", *imports, "contract Layouts {", *fields, "}"
    ])}
    outputs = {f"src/{name}.sol": {name: ["storageLayout", "evm.methodIdentifiers"]} for name in PROXIES}
    outputs["Layouts.sol"] = {"Layouts": ["storageLayout"]}
    request = {"language": "Solidity", "sources": units,
               "settings": {"remappings": remappings, "outputSelection": outputs}}
    result = json.loads(run(solc, "--standard-json", "--base-path", ".", data=json.dumps(request).encode()))
    errors = [e["formattedMessage"] for e in result.get("errors", []) if e["severity"] == "error"]
    if errors:
        raise SystemExit("\n".join(errors))
    return result["contracts"]


def describe(layout, field, path=()):
    key = field["type"]
    t = layout["types"][key]
    ident = (t["label"], t["numberOfBytes"], t["encoding"])
    if key in path:
        return ident
    nested = path + (key,)
    members = tuple(describe(layout, m, nested) for m in t.get("members", []))
    references = tuple(describe(layout, {"type": t[k]}, nested)
                       for k in ("base", "key", "value") if k in t)
    return field.get("label"), field.get("slot"), field.get("offset"), ident, members, references


def compare(name, old, new, index=None):
    def entries(layout):
        fields = layout["storage"]
        if index is not None:
            fields = layout["types"][fields[index]["type"]]["members"]
        return [describe(layout, f) for f in fields]

    before, after = entries(old), entries(new)
    if before != after[:len(before)] or (index is None and len(before) != len(after)):
        raise SystemExit(f"Storage mismatch in {name}")
    print(f"{name} preserved {len(before)} fields, appended {len(after) - len(before)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", default=BASE)
    parser.add_argument("--solc", default=str(Path.home() / ".svm/0.8.28/solc-0.8.28"))
    args = parser.parse_args()
    remappings = run("forge", "remappings").decode().splitlines()
    old = compile_layout(args.solc, args.base, remappings)
    new = compile_layout(args.solc, None, remappings)
    count = 0
    for name in PROXIES:
        a, b = (build[f"src/{name}.sol"][name] for build in (old, new))
        compare(name, a["storageLayout"], b["storageLayout"])
        for signature, selector in a["evm"]["methodIdentifiers"].items():
            if b["evm"]["methodIdentifiers"].get(signature) != selector:
                raise SystemExit(f"Missing {name}.{signature}")
            count += 1
    for i, name in enumerate(STRUCTS):
        compare(name, *(build["Layouts.sol"]["Layouts"]["storageLayout"] for build in (old, new)), index=i)
    print(f"Preserved {count} existing function selectors")


if __name__ == "__main__":
    main()
