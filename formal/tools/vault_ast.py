"""Lower the two pure ProportionalVaultMath functions to checked Lean operations.

Reject out-of-fragment nodes. Resolve variables and OpenZeppelin calls by
declaration ID. All generated variable names are internal, never Solidity text.
"""

from pathlib import Path

if __package__:
    from .fee_ast import number
else:
    from fee_ast import number

TARGET = Path(__file__).resolve().parents[1] / "Cyber" / "VaultMath.lean"
MATH = "dependencies/openzeppelin-contracts/contracts/utils/math/Math.sol"
VAULT = "src/libs/ProportionalVaultMath.sol"
OPS = {
    "+": "add",
    "-": "sub",
    "<<": "shl",
    ">>": "shr",
    "&": "band",
    "==": "eq",
    "!=": "ne",
    ">": "gt",
    ">=": "ge",
    "||": "either",
    "&&": "both",
}


def check(ok, what):
    if not ok:
        raise ValueError("Unsupported vault syntax: " + what)


def library(sources, path, name):
    (lib,) = [n for n in sources[path]["ast"]["nodes"] if n.get("name") == name]
    check(lib["nodeType"] == "ContractDefinition" and lib["contractKind"] == "library", path)
    return lib


def lower(fn, math, calls):
    name = fn["name"]
    params = fn["parameters"]["parameters"]
    results = fn["returnParameters"]["parameters"]
    check(
        fn["nodeType"] == "FunctionDefinition"
        and fn["visibility"] == "internal"
        and fn["stateMutability"] == "pure"
        and not fn["modifiers"],
        "signature",
    )
    check(
        len(params) == 4
        and len(results) == (1 if name == "balance" else 2)
        and all(p["typeDescriptions"]["typeString"] == "uint256" for p in params + results),
        "types",
    )
    check(fn["body"]["nodeType"] == "Block", "body")
    env = {p["id"]: f"x{i}" for i, p in enumerate(params)}
    result = "Nat" if name == "balance" else "(Nat × Nat)"
    lines = [f"def {name} (x0 x1 x2 x3 : Nat) : Option {result} := do"]

    def expr(n):
        kind = n["nodeType"]
        if kind == "Literal":
            return f"(some {number(n)})"
        if kind == "Identifier":
            return f"(some {env[n['referencedDeclaration']]})"
        if kind == "TupleExpression":
            (a,) = n["components"]
            return expr(a)
        if kind == "BinaryOperation":
            op = n["operator"]
            want = "uint256" if op in ("+", "-", "<<", ">>", "&") else "bool"
            check(n["typeDescriptions"]["typeString"] == want, "operation type")
            return f"({OPS[op]} {expr(n['leftExpression'])} {expr(n['rightExpression'])})"
        check(kind == "FunctionCall" and n["kind"] == "functionCall" and not n["names"], "call")
        callee = n["expression"]
        if callee["nodeType"] == "MemberAccess":
            receiver = callee["expression"]
            check(
                receiver["nodeType"] == "Identifier" and receiver["referencedDeclaration"] == math["id"],
                "Math binding",
            )
            fun = calls[callee["referencedDeclaration"]]
        else:
            check(
                callee["nodeType"] == "Identifier"
                and callee["name"] == "mulmod"
                and callee["referencedDeclaration"] < 0,
                "mulmod builtin",
            )
            fun = "mulMod"
        check(len(n["arguments"]) == (1 if fun == "log2" else 3), "arity")
        return "(" + fun + " " + " ".join(expr(x) for x in n["arguments"]) + ")"

    def bind(key, value):
        var = f"v{len(lines)}"
        lines.append(f"  let {var} ← {value}")
        env[key] = var

    for stmt in fn["body"]["statements"]:
        kind = stmt["nodeType"]
        if kind == "VariableDeclarationStatement":
            (d,) = stmt["declarations"]
            check(d["typeDescriptions"]["typeString"] == "uint256", "local type")
            bind(d["id"], expr(stmt["initialValue"]))
        elif kind == "IfStatement":
            check(not stmt.get("falseBody"), "else branch")
            cond = expr(stmt["condition"])
            body = stmt["trueBody"]
            if body["nodeType"] == "Block":
                (body,) = body["statements"]
            if body["nodeType"] == "Return":
                check(name == "balance", "single value return")
                lines.append(f"  if ← {cond} then return ← {expr(body['expression'])}")
            else:
                check(body["nodeType"] == "ExpressionStatement", "branch")
                op = body["expression"]
                check(
                    op["nodeType"] == "UnaryOperation" and op["subExpression"]["nodeType"] == "Identifier",
                    "increment or decrement",
                )
                old = expr(op["subExpression"])
                fun = {"++": "add", "--": "sub"}[op["operator"]]
                bind(
                    op["subExpression"]["referencedDeclaration"],
                    f"select {cond} ({fun} {old} (some 1)) {old}",
                )
        elif kind == "ExpressionStatement":
            op = stmt["expression"]
            check(
                op["nodeType"] == "Assignment"
                and op["operator"] == "="
                and op["leftHandSide"]["nodeType"] == "Identifier",
                "assignment",
            )
            bind(op["leftHandSide"]["referencedDeclaration"], expr(op["rightHandSide"]))
        else:
            check(
                kind == "Return" and name == "balance" and stmt == fn["body"]["statements"][-1],
                "final return",
            )
            lines.append("  " + expr(stmt["expression"]))
    if name == "reduce":
        lines.append("  return (" + ", ".join(env[n["id"]] for n in results) + ")")
    else:
        check(fn["body"]["statements"][-1]["nodeType"] == "Return", "missing return")
    return "\n".join(lines)


def render(sources):
    math = library(sources, MATH, "Math")
    vault = library(sources, VAULT, "ProportionalVaultMath")
    calls = {}
    for name, count in [("log2", 1), ("mulDiv", 3)]:
        (fn,) = [
            n for n in math["nodes"] if n.get("name") == name and len(n["parameters"]["parameters"]) == count
        ]
        check(
            fn["stateMutability"] == "pure"
            and all(
                p["typeDescriptions"]["typeString"] == "uint256"
                for p in fn["parameters"]["parameters"] + fn["returnParameters"]["parameters"]
            ),
            "Math types",
        )
        calls[fn["id"]] = name
    terms = []
    for name in ("reduce", "balance"):
        (fn,) = [n for n in vault["nodes"] if n.get("name") == name]
        terms.append(lower(fn, math, calls))
    return (
        "import Cyber.Word\n\n-- Generated by formal/tools/vault_ast.py from ProportionalVaultMath.\n"
        "namespace Cyber.Word\n\n" + "\n\n".join(terms) + "\n\nend Cyber.Word\n"
    )


if __name__ == "__main__":
    from catalog import parse_sources

    print(render(parse_sources()[1]), end="")
