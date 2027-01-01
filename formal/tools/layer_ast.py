"""Translate four pure decision functions in the share and SAFO extensions.

The validator fragment only admits pure tests on typed members, constants and
enum tags. Its only effects are an immediate refusal or a final success. String
content enters through byte length. Error payloads do not enter the result.
"""

from pathlib import Path

if __package__:
    from .fee_ast import number
else:
    from fee_ast import number

TARGET = Path(__file__).resolve().parents[1] / "Cyber" / "LayerChecks.lean"
EXT = "src/storage/extensions/"
CONSTANTS = "src/CyberCorpConstants.sol"
# Only these projections can occur in a generated check.
FIELDS = {
    "CertificateData": {
        "isPartlyPaid": "bool",
        "amountPaid": "uint256",
        "totalConsideration": "uint256",
    },
    "SeriesTerms": {
        "authorizedShares": "uint256",
        "parValue": "uint256",
        "isConvertible": "bool",
        "conversionPrice": "uint256",
        "targetConversionSeriesId": "string",
        "hasMandatoryConversion": "bool",
        "dividendType": "enum DividendType",
        "dividendRate": "uint256",
        "dividendAccrualStartDate": "uint256",
        "liquidationPreferenceType": "enum LiquidationPreferenceType",
        "participationCap": "uint256",
        "isRedeemable": "bool",
        "redemptionPrice": "uint256",
        "redemptionType": "enum RedemptionType",
    },
    "SAFOData": {
        "schemaVersion": "uint8",
        "minProjectReserve": "uint256",
        "outsideDateEnabled": "bool",
        "outsideDate": "uint256",
        "hasUnlockParameters": "bool",
        "unlockStartTimeType": "enum UnlockStartTimeType",
        "unlockStartTime": "uint256",
        "unlockingPeriod": "uint256",
        "unlockingCliffPeriod": "uint256",
        "unlockingCliffPercentage": "uint256",
        "unlockingIntervalType": "enum UnlockingIntervalType",
    },
}


def check(ok, what):
    if not ok:
        raise ValueError("Unsupported extension syntax: " + what)


def typed(n):
    return n["typeDescriptions"]["typeString"]


def named(nodes, name, kind):
    (n,) = [n for n in nodes if n.get("name") == name]
    check(n["nodeType"] == kind, name)
    return n


def pure(contract, name):
    fn = named(contract["nodes"], name, "FunctionDefinition")
    check(
        fn["stateMutability"] == "pure" and not fn["modifiers"] and fn["body"]["nodeType"] == "Block",
        "function signature",
    )
    return fn["parameters"]["parameters"], fn["returnParameters"]["parameters"], fn["body"]["statements"]


def contributors(lib):
    params, results, statements = pure(lib, "_deriveContributors")
    check(
        len(params) == 5 and len(results) == 3 and all(typed(n) == "bool" for n in params + results),
        "bool arguments",
    )
    env = {n["id"]: "x" + str(i) for i, n in enumerate(params)}
    targets = [n["id"] for n in results]

    def expr(n):
        check(typed(n) == "bool", "bool expression")
        if n["nodeType"] == "Literal":
            check(n["value"] in ("true", "false"), "bool literal")
            return n["value"]
        if n["nodeType"] == "Identifier":
            return env[n["referencedDeclaration"]]
        check(n["nodeType"] == "BinaryOperation" and n["operator"] == "&&", "conjunction")
        return "(" + expr(n["leftExpression"]) + " && " + expr(n["rightExpression"]) + ")"

    lines = ["def contributors (x0 x1 x2 x3 x4 : Bool) : Bool × Bool × Bool :="]
    for s in statements:
        if s["nodeType"] == "ExpressionStatement":
            op = s["expression"]
            check(
                op["nodeType"] == "Assignment"
                and op["operator"] == "="
                and op["leftHandSide"]["nodeType"] == "Identifier",
                "bool assignment",
            )
            key = op["leftHandSide"]["referencedDeclaration"]
            check(key in targets, "output")
            env[key] = expr(op["rightHandSide"])
        else:
            check(s["nodeType"] == "IfStatement" and not s.get("falseBody"), "early return")
            ret = s["trueBody"]
            check(ret["nodeType"] == "Return" and ret["expression"]["nodeType"] == "TupleExpression", "tuple")
            a, b, c = (expr(x) for x in ret["expression"]["components"])
            lines.append(f"  if {expr(s['condition'])} then ({a}, {b}, {c}) else")
    lines.append("  (" + ", ".join(env[k] for k in targets) + ")")
    return "\n".join(lines)


def constants(contract):
    values = {}

    def value(n):
        kind = n["nodeType"]
        if kind == "Literal":
            return number(n)
        if kind == "Identifier":
            return values[n["referencedDeclaration"]]
        check(kind == "BinaryOperation" and n["operator"] in ("*", "**"), "constant")
        x, y = value(n["leftExpression"]), value(n["rightExpression"])
        if n["operator"] == "*":
            return x * y
        check(y < 256, "constant exponent")
        return x**y

    for key in ["SCHEMA_VERSION", "PERCENTAGE_PRECISION", "ONE_HUNDRED_PERCENT"]:
        n = named(contract["nodes"], key, "VariableDeclaration")
        check(n["constant"] and typed(n) in ("uint8", "uint256"), "constant type")
        v = value(n["value"])
        check(0 <= v < 2 ** int(typed(n)[4:]), "constant range")
        values[n["id"]] = v
    return values


def validator(contract, types, record, method):
    params, results, body = pure(contract, method)
    (param,) = params
    struct = named(types, record, "StructDefinition")
    check(
        typed(param) == "struct " + record and param["typeName"]["referencedDeclaration"] == struct["id"],
        "struct argument",
    )
    table = {}
    tags = {}
    declaration = ["structure " + record + " where"]
    for key, ty in FIELDS[record].items():
        field = named(struct["members"], key, "VariableDeclaration")
        check(typed(field) == ty, "field type")
        if ty.startswith("enum "):
            enum = named(types, ty[5:], "EnumDefinition")
            check(
                enum["id"] == field["typeName"]["referencedDeclaration"] and len(enum["members"]) <= 256,
                "enum type",
            )
            tags.update({v["id"]: (enum["id"], i) for i, v in enumerate(enum["members"])})
        name = key + "Bytes" if ty == "string" else key
        table[field["id"]] = "s." + name
        declaration.append(f"  {name} : {'Bool' if ty == 'bool' else 'Nat'}")
    is_safo = record == "SAFOData"
    fixed = constants(contract) if is_safo else {}

    def expr(n):
        kind = n["nodeType"]
        if kind == "Literal":
            return str(number(n))
        if kind == "Identifier":
            return str(fixed[n["referencedDeclaration"]])
        if kind == "MemberAccess":
            base = n["expression"]
            if n["memberName"] == "length":
                check(
                    base["nodeType"] == "FunctionCall"
                    and base["kind"] == "typeConversion"
                    and typed(base) == "bytes memory",
                    "byte length",
                )
                (arg,) = base["arguments"]
                check(typed(arg) == "string memory", "string length")
                return field_expr(arg)
            if n["referencedDeclaration"] in tags:
                eid, tag = tags[n["referencedDeclaration"]]
                check(base["nodeType"] == "Identifier" and base["referencedDeclaration"] == eid, "enum")
                return str(tag)
            check(typed(n) != "string memory", "raw string")
            return field_expr(n)
        if kind == "FunctionCall":
            (arg,) = n["arguments"]
            check(
                n["kind"] == "typeConversion" and typed(n) == "uint8" and typed(arg).startswith("enum "),
                "enum conversion",
            )
            return expr(arg)
        check(typed(n) == "bool", "comparison")
        if kind == "UnaryOperation":
            check(n["operator"] == "!", "negation")
            return "(!" + expr(n["subExpression"]) + ")"
        check(
            kind == "BinaryOperation" and n["operator"] in ("&&", "||", "!=", "==", ">", ">="), "binary test"
        )
        op = n["operator"]
        term = f"({expr(n['leftExpression'])} {op} {expr(n['rightExpression'])})"
        return "(decide " + term + ")" if op in (">", ">=") else term

    def field_expr(n):
        check(
            n["nodeType"] == "MemberAccess"
            and n["expression"]["nodeType"] == "Identifier"
            and n["expression"]["referencedDeclaration"] == param["id"],
            "field binding",
        )
        return table[n["referencedDeclaration"]]

    def check_result(n, expected):
        check(n["nodeType"] == "Return" and n["expression"]["nodeType"] == "TupleExpression", "result")
        ok, msg = n["expression"]["components"]
        check(
            ok["nodeType"] == "Literal"
            and typed(ok) == "bool"
            and ok["value"] == expected
            and msg["nodeType"] == "Literal"
            and msg["kind"] == "string",
            "literal result",
        )

    def clause(n):
        kind = n["nodeType"]
        if kind == "Block":
            return conjunction(n["statements"])
        if kind == "IfStatement":
            test = expr(n["condition"])
            yes = clause(n["trueBody"])
            no = clause(n["falseBody"]) if n.get("falseBody") else "true"
            if yes == "false" and no == "true":
                return "(!" + test + ")"
            return f"(if {test} then {yes} else {no})"
        if is_safo:
            check(kind == "RevertStatement", "revert")
        else:
            check_result(n, "false")
        return "false"

    def conjunction(stmts):
        if len(stmts) == 1:
            return clause(stmts[0])
        return "(" + " && ".join(clause(n) for n in stmts) + ")" if stmts else "true"

    if is_safo:
        check(not results, "SAFO result")
    else:
        check([typed(r) for r in results] == ["bool", "string"], "validator result")
        check_result(body[-1], "true")
        body = body[:-1]
    check(body, "empty validator")
    declaration += [
        "",
        f"def valid{record} (s : {record}) : Bool :=",
        "  " + " &&\n  ".join(format_condition(clause(n)) for n in body),
    ]
    return "\n".join(declaration)


def format_condition(text):
    if len(text) <= 100:
        return text
    return (
        text.replace(" then ", " then\n    ")
        .replace(" else ", "\n   else\n    ")
        .replace(" && ", " &&\n     ")
        .replace(" || ", " ||\n     ")
    )


def render(sources):
    def nodes(file):
        return sources[EXT + file + ".sol"]["ast"]["nodes"]

    logic = named(nodes("ShareExtensionLogic"), "ShareExtensionLogic", "ContractDefinition")
    safo = named(nodes("SAFOExtension"), "SAFOExtension", "ContractDefinition")
    lib = named(nodes("ShareCertDataLayerLib"), "ShareCertDataLayerLib", "ContractDefinition")
    sections = [
        "import Std\n\n-- Generated by formal/tools/layer_ast.py. Enum tags start at zero.\nnamespace Cyber.Layers",
        contributors(lib),
        validator(logic, nodes("ShareExtension"), "CertificateData", "_validateCertificateDataInternal"),
        validator(logic, nodes("ShareExtension"), "SeriesTerms", "_validateSeriesTermsInternal"),
        validator(safo, nodes("SAFOExtension") + sources[CONSTANTS]["ast"]["nodes"], "SAFOData", "_validate"),
        "end Cyber.Layers\n",
    ]
    return "\n\n".join(sections)


if __name__ == "__main__":
    from catalog import parse_sources

    print(render(parse_sources()[1]), end="")
