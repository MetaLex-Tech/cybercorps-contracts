#!/usr/bin/env python3
"""Check or write the contract data in deploy-scrip-pool-fee-hook.html.

    python3 script/browser/generate-scrip-pool-fee-hook-page.py           # page = frozen compiler inputs
    python3 script/browser/generate-scrip-pool-fee-hook-page.py --source  # page = frozen inputs = current source
    python3 script/browser/generate-scrip-pool-fee-hook-page.py --write   # write both from the current source

The first mode compiles the two frozen inputs in scrip-pool-fee-hook/ with solc and compares the result with the page.
It does not read src/, so a later change of a contract, a dependency or forge does not affect it. CI runs it.

The other two modes build the current source and run DeployScripPoolFeeHookScript on each chain of the page. Run
--source by hand before the first deployment. Do not run --write after the first deployment: if the source changed, the
page shows new addresses and does not find the contracts that are already deployed.

The build uses this repository's foundry.toml and one added setting: FOUNDRY_AUTO_DETECT_REMAPPINGS=false, so that
forge uses remappings.txt only. CREATE2 makes the address from the init code, and the init code ends with a hash of the
compiler's metadata, which lists the remappings. Without the setting, forge adds a remapping for each checked-out
submodule, and some of them hold the full path of the checkout. The same source then gives a different address in each
folder. The executable code is the same in both cases.
"""

import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PAGE = ROOT / "script/browser/deploy-scrip-pool-fee-hook.html"
FROZEN = ROOT / "script/browser/scrip-pool-fee-hook"
SCRIPT = "script/browser/scrip-pool-fee-hook-page-data.s.sol"
OUT = ROOT / "cache/scrip-pool-fee-hook-page"
BLOCK = re.compile(r'(<script type="application/json" id="deployment-data">\n)(.*?)(\n</script>)', re.S)

# Key of the creation code in the page, source file, contract.
CONTRACTS = [
    ("borgAuthCreationCode", "src/libs/auth.sol", "BorgAuth"),
    ("hookCreationCode", "src/hooks/uniswap/MetalexIssuerFeeHook.sol", "MetalexIssuerFeeHook"),
]

# The bytecode decides the addresses, so each of these is part of the result. A forge version with another
# default would change one of them without a change in this repository.
SOLC = "0.8.28+commit.7893614a"
SETTINGS = {
    "viaIR": True,
    "optimizer": {"enabled": True, "runs": 15},
    "evmVersion": "prague",
    "bytecodeHash": "ipfs",
}


def find_solc():
    """The compiler that forge installs, or a solc 0.8.28 on the PATH."""
    data = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
    places = [data / "svm/0.8.28/solc-0.8.28", Path.home() / ".svm/0.8.28/solc-0.8.28", shutil.which("solc")]
    for place in places:
        if place and Path(place).is_file():
            version = subprocess.run([place, "--version"], capture_output=True, text=True, check=True).stdout
            if SOLC in version:
                return place
    return None


def compile_frozen(solc, path, name):
    text = (FROZEN / f"{name}.input.json").read_text(encoding="utf-8")
    output = json.loads(subprocess.run([solc, "--standard-json"], input=text, capture_output=True, text=True, check=True).stdout)
    errors = [error["formattedMessage"] for error in output.get("errors", []) if error["severity"] == "error"]
    if errors:
        sys.exit("\n".join(errors))
    return "0x" + output["contracts"][path][name]["evm"]["bytecode"]["object"]


def build_source():
    """The page data and the two compiler inputs of the current source."""
    env = {key: value for key, value in os.environ.items() if not key.startswith(("FOUNDRY_", "DAPP_"))}
    env |= {
        "FOUNDRY_AUTO_DETECT_REMAPPINGS": "false",
        "FOUNDRY_OUT": str(OUT / "out"),
        "FOUNDRY_CACHE_PATH": str(OUT / "cache"),
    }
    command = ["forge", "script", SCRIPT, "--sig", "data()", "--json", "--use", "solc:0.8.28"]
    run = subprocess.run(command, cwd=ROOT, env=env, capture_output=True, text=True)
    if run.returncode:
        sys.exit(run.stderr or run.stdout[-2000:])
    line = next(line for line in run.stdout.splitlines() if line.startswith('{"logs"'))
    data = json.loads(next(log for log in json.loads(line)["logs"] if log.startswith("{")))

    inputs = {}
    for _, path, name in CONTRACTS:
        metadata = json.loads((OUT / "out" / Path(path).name / f"{name}.json").read_text())["metadata"]
        settings = metadata["settings"]
        actual = {
            "viaIR": settings.get("viaIR", False),
            "optimizer": settings["optimizer"],
            "evmVersion": settings["evmVersion"],
            "bytecodeHash": settings["metadata"]["bytecodeHash"],
        }
        if metadata["compiler"]["version"] != SOLC or actual != SETTINGS:
            sys.exit(f"{name}: the compiler is {metadata['compiler']['version']} with {actual}, but the page needs {SOLC} with {SETTINGS}")
        inputs[name] = json.dumps({
            "language": "Solidity",
            "sources": {source: {"content": (ROOT / source).read_bytes().decode()} for source in sorted(metadata["sources"])},
            "settings": {
                "remappings": settings["remappings"],
                "optimizer": settings["optimizer"],
                "metadata": settings["metadata"],
                "evmVersion": settings["evmVersion"],
                "viaIR": settings["viaIR"],
                "libraries": {},
                "outputSelection": {"*": {"*": ["abi", "evm.bytecode.object", "evm.deployedBytecode.object", "metadata"]}},
            },
        }, indent=1) + "\n"
    return {"compiler": {"solc": SOLC} | SETTINGS | {"remappings": "remappings.txt only"}} | data, inputs


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode not in ("", "--source", "--write"):
        sys.exit(__doc__)
    page = PAGE.read_text(encoding="utf-8")
    if len(BLOCK.findall(page)) != 1:
        sys.exit(f"{PAGE}: expected one deployment-data block")

    if mode:
        data, inputs = build_source()
        updated = BLOCK.sub(lambda match: match[1] + json.dumps(data, indent=1) + match[3], page)
        if mode == "--write":
            FROZEN.mkdir(exist_ok=True)
            for name, text in inputs.items():
                (FROZEN / f"{name}.input.json").write_text(text, encoding="utf-8", newline="")
            PAGE.write_text(updated, encoding="utf-8")
            page = updated
            print("Wrote the page data and the frozen inputs.")
        elif updated != page:
            sys.exit("The page data is not equal to the current source, script or settings.")
        else:
            for name, text in inputs.items():
                if (FROZEN / f"{name}.input.json").read_text(encoding="utf-8") != text:
                    sys.exit(f"{name}.input.json is not equal to the current source or settings.")
            print("The page data and the frozen inputs are equal to the current source.")

    solc = find_solc()
    if not solc:
        message = f"No solc {SOLC} found, so the page was not compared with the frozen inputs. `forge build` installs it."
        if os.environ.get("GITHUB_ACTIONS"):
            print(f"::warning::{message}")
            return
        sys.exit(message)
    data = json.loads(BLOCK.search(page)[2])
    for key, path, name in CONTRACTS:
        if compile_frozen(solc, path, name) != data[key]:
            sys.exit(f"{name}: the creation code in the page is not equal to the frozen input.")
    print("The creation code in the page is equal to the frozen inputs.")


if __name__ == "__main__":
    main()
