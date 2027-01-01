"""Validate the Markdown catalogue against solc's AST and Lean's environment."""

import argparse
import json
import os
import re
import shutil
import subprocess
from collections import Counter, defaultdict
from dataclasses import dataclass
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory

if __package__:
    from . import fee_ast, layer_ast, quote_ast, vault_ast
else:
    import fee_ast
    import layer_ast
    import quote_ast
    import vault_ast

HERE = Path(__file__).resolve().parents[1]
ROOT = HERE.parent
KINDS = ("State", "Step", "Guard", "Value", "Limit", "Trust", "Progress")
THEOREM = re.compile(r"[A-Z]\w*\.[a-z]\w*")
BASE = "10db2c1f42933198c5b9d9fdd89fd58b1001a649"
PIN = "ea980d5d1ca945dccf46542d65c183e86ed9df69fee0087f6a9d92127b70e880"


def require(test, message):
    if not test:
        raise SystemExit(message)


def read_rows(directory=HERE / "catalog"):
    ids = set()
    next_index = Counter()
    owners = {}
    for file in sorted(directory.glob("*.md")):
        count = 0
        for no, line in enumerate(file.read_text().splitlines(), 1):
            if "|" not in line or line in (
                "| ID | Kind | Property | Source | Lean |",
                "|---|---|---|---|---|",
            ):
                continue
            location = f"{file.name} line {no}"
            fields = [s.strip() for s in line.split("|")]
            require(len(fields) == 7 and not fields[0] and not fields[-1], location)
            _, key, kind, claim, refs, lean, _ = fields
            require(re.fullmatch(r"[A-Z]{2,8}-\d{2,3}", key) and key not in ids, location + ": " + key)
            require(kind in KINDS and claim and refs and lean, key + ": incomplete entry")
            group, _ = key.split("-")
            next_index[group] += 1
            require(key == f"{group}-{next_index[group]:02}", location + ": gap or out-of-order ID " + key)
            require(owners.setdefault(group, file) == file, "Split rule group: " + group)
            count += 1
            ids.add(key)
            names = lean.split() if lean != "-" else []
            require(all(THEOREM.fullmatch(n) for n in names), key + ": invalid theorem reference")
            require(len(set(names)) == len(names), key + ": duplicate theorem")
            yield key, kind, refs.split(), names, file.name, claim
        require(count, f"Empty chapter: {file.name}")
    require(ids, "Missing catalogue")


def compiler():
    candidates = (
        [os.environ["SOLC"]]
        if "SOLC" in os.environ
        else [
            "solc-0.8.28",
            str(Path.home() / ".local/share/svm/0.8.28/solc-0.8.28"),
            str(Path.home() / ".svm/0.8.28/solc-0.8.28"),
            "solc",
        ]
    )
    for candidate in candidates:
        if path := shutil.which(candidate):
            return str(Path(path).resolve())
    raise SystemExit("Set SOLC to the path of a native solc 0.8.28 compiler")


def parse_sources():
    solc = compiler()
    version = subprocess.check_output([solc, "--version"], text=True)
    require("Version: 0.8.28+" in version, "Use solc 0.8.28")
    paths = sorted(p.relative_to(ROOT) for p in (ROOT / "src").rglob("*.sol"))
    sources = {str(p): {"content": (ROOT / p).read_bytes().decode("utf-8")} for p in paths}
    settings = {
        "remappings": (ROOT / "remappings.txt").read_text().splitlines(),
        "outputSelection": {"*": {"": ["ast"]}},
    }
    request = {"language": "Solidity", "sources": sources, "settings": settings}
    result = subprocess.run(
        [solc, "--base-path", ".", "--standard-json"],
        cwd=ROOT,
        input=json.dumps(request),
        stdout=subprocess.PIPE,
        text=True,
        check=True,
    )
    output = json.loads(result.stdout)
    errors = [e["formattedMessage"] for e in output.get("errors", []) if e["severity"] == "error"]
    require(not errors, "\n".join(errors))
    # Include the imported dependencies in the pin, not just the local sources.
    digest = sha256()
    for name in sorted(output["sources"]):
        digest.update(name.encode() + b"\0" + sha256((ROOT / name).read_bytes()).digest())
    return paths, output["sources"], digest.hexdigest()


def references(node):
    """Only direct solc declaration links. Never infer dynamic calls."""
    if isinstance(node, dict):
        if "referencedDeclaration" in node:
            yield node["referencedDeclaration"]
        for value in node.values():
            yield from references(value)
    elif isinstance(node, list):
        for value in node:
            yield from references(value)


@dataclass(frozen=True)
class Body:
    path: Path
    line: int
    ref: str
    category: str
    links: frozenset[int]


def declarations(paths, sources):
    """Count bodies separately even when a rule names more than one overload."""
    bodies, fields, groups = {}, Counter(), defaultdict(set)
    for path in paths:
        data = (ROOT / path).read_bytes()
        for contract in sources[str(path)]["ast"]["nodes"]:
            for n in contract.get("nodes", []) + [contract]:
                if n["nodeType"] == "VariableDeclaration" and n["visibility"] == "public":
                    fields[path] += 1
                if n["nodeType"] not in ("ModifierDefinition", "FunctionDefinition") or not n.get("body"):
                    continue
                name = n["name"] or n["kind"]
                ref = path.stem + "." + name
                start, size, _ = map(int, n["src"].split(":"))
                line = data[:start].count(b"\n") + 1
                category = "internal"
                if n["nodeType"] == "FunctionDefinition" and n["visibility"] in ("external", "public"):
                    category = "read" if n["stateMutability"] in ("view", "pure") else "write"
                bodies[n["id"]] = Body(path, line, ref, category, frozenset(references(n)))
                if n["nodeType"] == "ModifierDefinition":
                    continue
                body = re.sub(rb"\s+", b"", data[start : start + size])
                mods = {m["modifierName"]["name"] for m in n["modifiers"]}
                if name == "constructor" and body.endswith(b"{_disableInitializers();}"):
                    groups["@locked"].add(ref)
                if name == "initialize" and "initializer" in mods:
                    groups["@initializer"].add(ref)
                if name == "_authorizeUpgrade" and "onlyOwner" in mods:
                    groups["@upgrade"].add(ref)
    return bodies, fields, groups


def classify(bodies, mapped):
    missing = sorted({b.ref for b in bodies.values() if b.category != "internal" and not mapped.get(b.ref)})
    require(not missing, "Missing public or external references: " + " ".join(missing))
    direct = {k for k, b in bodies.items() if mapped.get(b.ref)}
    visited, frontier = set(direct), direct
    while frontier:
        frontier = {i for k in frontier for i in bodies[k].links if i in bodies and i not in visited}
        visited.update(frontier)
    return {k: "direct" if k in direct else "linked" if k in visited else "other" for k in bodies}


# Disposition of helpers with no compiler reference path from a named rule.
# A new file in this list needs an explicit source review.
HELPERS = {
    "CertificateImageBuilder": "Alternate credential renderer and formatting helpers.",
    "IssuanceManager": "Unused factory-or-owner modifier. It grants no access on its own.",
    "lexchexStorage": "Legacy certificate URI field accessors.",
    "CyberSharesStorage": "Separate legacy balances, ownership, enumeration and metadata helpers. No claim that a public entry point runs them.",
    "IssuanceManagerStorage": "Internal printer removal. No removal transition in the class model.",
    "LedgerEntryTokenStorage": "Raw getters and setters for lot, hook, legend and extension data.",
    "RoundManagerFactoryStorage": "Internal base fee getter. The effective caller rate has its own rule.",
    "SecondaryTradeStorage": "Internal test for a nonzero escrow counterparty.",
}


def source_index(paths, bodies, fields, mapped, chapters, pin):
    status = classify(bodies, mapped)
    totals = Counter(b.category for b in bodies.values())
    counts = Counter((b.path, b.category) for b in bodies.values())
    classes = Counter(status.values())
    unused = defaultdict(list)
    for k, b in bodies.items():
        if status[k] == "other":
            unused[b.path].append(b)
    require(set(HELPERS) == {p.stem for p in unused}, "Review the internal helper dispositions")
    title = (
        f"{len(paths)} files, {totals['write']} public or external write declarations, "
        f"{totals['read']} read declarations and {sum(fields.values())} public fields."
    )
    detail = (
        f"Of {len(bodies)} function and modifier bodies, {classes['direct']} have a direct catalogue reference, "
        f"{classes['linked']} have a static reference path from one and {classes['other']} are listed below."
    )
    print(title)
    print(detail)
    index = [
        "# Source coverage",
        "",
        f"Base revision [{BASE[:10]}](https://github.com/MetaLex-Tech/cybercorps-contracts/tree/{BASE}/src).",
        f"The SHA-256 digest of the sorted Solidity sources and imports is `{pin}`.",
        "",
        title,
        "",
        (
            "Every public or external body has a direct reference by file and function name. "
            "Writes include constructors and public library functions. Reads are pure or view functions. "
            "Each overload counts separately. A name can refer to several bodies. Public fields include constants "
            "and are counted separately from explicit functions. Internal includes private functions and modifiers. "
            "Interface declarations without bodies and inherited dependency functions do not enter the body counts."
        ),
        "",
        detail,
        "These are navigation checks. Neither a reference nor an entry in a chapter proves a body correct.",
        "",
        "| Solidity source | Writes | Reads | Public fields | Internal | Catalogue chapters or scope |",
        "|---|---:|---:|---:|---:|---|",
    ]
    for path in paths:
        stem = path.stem
        scope = ", ".join(f"[{Path(c).stem}](catalog/{c})" for c in sorted(chapters[stem]))
        if not scope:
            if stem == "IssuanceManagerWithMigration":
                scope = "Commented out"
            elif stem in ("CyberCorpConstants", "FeeTypes"):
                scope = "Data definitions"
            elif not any(b.path == path for b in bodies.values()):
                scope = "Interface"
            else:
                raise SystemExit("Missing file reference: " + stem)
        index.append(
            f"| [{stem}](../{path}) | {counts[path, 'write']} | {counts[path, 'read']} | "
            f"{fields[path]} | {counts[path, 'internal']} | {scope} |"
        )
    index += [
        "",
        "## Other internal helpers",
        "",
        (
            "The compiler reference walk follows declaration IDs inside the project. It does not resolve runtime "
            "dispatch, inline assembly or external callers. Absence of a path does not prove dead code."
        ),
        "",
    ]
    for path in sorted(unused):
        index += [
            f"### {path.stem}",
            "",
            HELPERS[path.stem],
            "",
            ", ".join(f"[{b.ref.split('.')[1]}](../{path}#L{b.line})" for b in unused[path]),
            "",
        ]
    return "\n".join(index)


def expand(items, groups):
    for item in items:
        if item in groups:
            yield from sorted(groups[item])
        else:
            stem, dot, names = item.partition(".")
            require(dot, "Bad reference: " + item)
            for name in names.split(","):
                yield stem + "." + name


def proof_locations():
    # Convention: one Cyber.<namespace> per file, exported theorems start in column one.
    locations = {}
    for file in sorted((HERE / "Cyber").glob("*.lean")):
        ns = None
        for no, line in enumerate(file.read_text().splitlines(), 1):
            if m := re.match(r"^namespace Cyber\.(\w+)", line):
                ns = m[1]
            if m := re.match(r"^theorem (\w+)", line):
                name = f"{ns}.{m[1]}"
                require(ns and name not in locations, f"Invalid theorem declaration at {file}:{no}")
                locations[name] = (file.relative_to(HERE), no)
    return locations


def proof_script(theorems):
    """Ask Lean to inspect each declaration and its transitive axiom dependencies."""
    require(theorems and all(THEOREM.fullmatch(t) for t in theorems), "Invalid or empty theorem list")
    return (
        "import Cyber\nimport Lean\nopen Lean\nrun_cmd do\n"
        "  let env ← getEnv\n"
        "  for name in [" + ", ".join("`Cyber." + t for t in sorted(theorems)) + "] do\n"
        "    unless (env.find? name).any (fun c => c matches .thmInfo _) do\n"
        '      throwError "Expected theorem {name}"\n'
        "    for ax in ← collectAxioms name do\n"
        "      unless [`propext, `Quot.sound, `Classical.choice].contains ax do\n"
        '        throwError "{name} relies on {ax}"\n'
    )


def check_proofs(theorems):
    subprocess.run(["lake", "build", "Cyber"], cwd=HERE, check=True)
    with TemporaryDirectory() as temp:
        file = Path(temp) / "Check.lean"
        file.write_text(proof_script(theorems))
        subprocess.run(["lake", "env", "lean", str(file)], cwd=HERE, check=True)
    subprocess.run(["lake", "env", "lean", "--run", "Replay.lean"], cwd=HERE, check=True)
    print("Checked", len(theorems), "distinct linked Lean theorems and their axiom dependencies.")


def check_sources():
    paths, sources, pin = parse_sources()
    require(
        pin == PIN,
        f"Solidity source or dependency changed since {BASE}. Review before updating the pin. Current digest: {pin}",
    )
    require(
        fee_ast.TARGET.read_text() == fee_ast.render(sources),
        "PaymentFee.lean differs from computeFee. Review the AST and regenerate the term.",
    )
    require(
        vault_ast.TARGET.read_text() == vault_ast.render(sources),
        "VaultMath.lean differs from ProportionalVaultMath. Review the AST and regenerate the terms.",
    )
    require(
        layer_ast.TARGET.read_text() == layer_ast.render(sources),
        "LayerChecks.lean differs from the extension predicates. Review and regenerate the terms.",
    )
    require(
        quote_ast.TARGET.read_text() == quote_ast.render(sources),
        "Quote.lean differs from secondary fill pricing. Review and regenerate the terms.",
    )
    print(
        "Matched seven pure functions, the threshold test and the fill price block against the compiler AST."
    )
    return paths, sources, pin


def summary(rows, theorems):
    names = {
        file.name: file.read_text().splitlines()[0].removeprefix("# ")
        for file in (HERE / "catalog").glob("*.md")
    }
    questions = {
        "State": "What stays true at the specified observation points?",
        "Guard": "What must hold for this action or branch?",
        "Step": "What does the successful action change or preserve?",
        "Value": "What value does the function compute?",
        "Limit": "Which stronger interpretation fails or exceeds the implementation?",
        "Trust": "Which premise depends on a caller, another system or the initial state?",
        "Progress": "Which later action or response is needed?",
    }
    counts = Counter(row[1] for row in rows)
    linked = Counter(row[1] for row in rows if row[3])
    rules = sum(counts[k] for k in ("State", "Guard", "Step", "Value"))
    table = [
        "<!-- counts:start -->",
        "",
        "| Kind | Entries | With a Lean link | Question |",
        "|---|---:|---:|---|",
        *(f"| {k} | {counts[k]} | {linked[k]} | {q} |" for k, q in questions.items()),
        "",
        (
            f"There are **{rules} rules about the implementation** and "
            f"**{len(rows) - rules} limits, assumptions and progress requirements**. "
            "The counting unit is one reviewable rule about a particular operation or relationship. "
            "Related clauses sometimes share a row. A single quantified formula could combine many rows. "
            "The count gives no minimum specification size and no proof that the list characterizes every observable behavior."
        ),
        "",
        "| Chapter | Entries | State | With a Lean link |",
        "|---|---:|---:|---:|",
    ]
    for file, title in sorted(names.items()):
        selected = [r for r in rows if r[4] == file]
        table.append(
            f"| [{title}](catalog/{file}) | {len(selected)} | {sum(r[1] == 'State' for r in selected)} | "
            f"{sum(bool(r[3]) for r in selected)} |"
        )
    table.append(
        f"| **Total** | **{len(rows)}** | **{sum(r[1] == 'State' for r in rows)}** | "
        f"**{sum(bool(r[3]) for r in rows)}** |"
    )
    table += [
        "",
        f"The catalogue links {len(theorems)} distinct Lean theorems. A link may cover one part of an entry.",
        "",
        "<!-- counts:end -->",
    ]
    return "\n".join(table)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--index", action="store_true", help="Rebuild the source index after a manual review")
    parser.add_argument("--locate", metavar="ID", help="Show Solidity and Lean locations for a rule")
    parser.add_argument("--coverage-only", action="store_true", help="Skip Lean")
    parser.add_argument(
        "--export", type=Path, metavar="FILE", help="Write a new JSON index with every rule and location"
    )
    opts = parser.parse_args()
    paths, sources, pin = check_sources()
    require(len({p.stem for p in paths}) == len(paths), "Use unique source stems")
    bodies, fields, groups = declarations(paths, sources)
    refs = defaultdict(list)
    for b in bodies.values():
        refs[b.ref].append(b.line)
    rows = list(read_rows())
    mapped = defaultdict(list)
    chapters = defaultdict(set)
    kinds = Counter()
    linked = Counter()
    theorems = set()
    for key, kind, items, proofs, chapter, claim in rows:
        expanded = list(expand(items, groups))
        require(len(expanded) == len(set(expanded)), key + ": duplicate source reference")
        for ref in expanded:
            require(ref in refs, key + ": unknown function or modifier " + ref)
            mapped[ref].append(key)
            chapters[ref.split(".")[0]].add(chapter)
        kinds[kind] += 1
        if proofs:
            linked[kind] += 1
        theorems.update(proofs)
    print(f"{len(rows)} entries, {sum(linked.values())} with model evidence. By kind (entries / linked):")
    for kind in KINDS:
        print(f"  {kind}: {kinds[kind]} / {linked[kind]}")
    content = source_index(paths, bodies, fields, mapped, chapters, pin)
    by_stem = {p.stem: p for p in paths}
    locations = proof_locations()
    require(
        set(locations) == theorems,
        "Check the catalogue links and theorem declarations: " + str(set(locations) ^ theorems),
    )
    state = [
        "# State invariants",
        "",
        (
            "Generated from the [catalogue](README.md). Each proof link covers the model described in "
            "the [model guide](README.md#models-and-assumptions). The theorem may address only part of a row. "
            "The source links point to function declarations. They do not certify the implementation."
        ),
        "",
        "| Rule | Claim and scope | Solidity | Lean |",
        "|---|---|---|---|",
    ]
    export = []
    for key, kind, items, proofs, chapter, claim in rows:
        record = {
            "id": key,
            "kind": kind,
            "chapter": "formal/catalog/" + chapter,
            "claim": claim,
            "solidity": [],
            "lean": [],
        }
        export.append(record)
        if key == opts.locate:
            print(f"{key} [{kind}] {claim}")
        solidity = []
        for ref in expand(items, groups):
            stem, _, name = ref.partition(".")
            for line in refs[ref]:
                record["solidity"].append({"reference": ref, "path": str(by_stem[stem]), "line": line})
                solidity.append(f"[{name}](../{by_stem[stem]}#L{line})")
                if key == opts.locate:
                    print(f"{key} {ref} {by_stem[stem]}:{line}")
        evidence = []
        for t in proofs:
            file, line = locations[t]
            record["lean"].append({"theorem": "Cyber." + t, "path": "formal/" + str(file), "line": line})
            evidence.append(f"[{t}]({file}#L{line})")
            if key == opts.locate:
                print(f"{key} Cyber.{t} formal/{file}:{line}")
        if kind == "State":
            state.append(
                f"| [{key}](catalog/{chapter}) | {claim} | {', '.join(solidity)} | "
                f"{', '.join(evidence) or 'Open'} |"
            )
    require(not opts.locate or any(key == opts.locate for key, *_ in rows), "Unknown rule ID")
    guide = (HERE / "README.md").read_text()
    replaced, count = re.subn(
        r"<!-- counts:start -->.*?<!-- counts:end -->",
        lambda _: summary(rows, theorems),
        guide,
        flags=re.DOTALL,
    )
    require(count == 1, "Expected one counts table in the guide")
    for name, text in [
        ("sources.md", content),
        ("state.md", "\n".join(state) + "\n"),
        ("README.md", replaced),
    ]:
        target = HERE / name
        if opts.index:
            target.write_text(text)
        require(
            target.exists() and target.read_text() == text,
            f"{name} changed. Review the sources and catalogue before rebuilding the index.",
        )
    if not opts.coverage_only:
        check_proofs(theorems)
    if opts.export:
        data = {"base": BASE, "source_sha256": pin, "checked_lean": not opts.coverage_only, "rules": export}
        with opts.export.open("x", encoding="utf-8") as out:
            json.dump(data, out, indent=2, ensure_ascii=False)
            out.write("\n")


if __name__ == "__main__":
    main()
