"""Review fictional records locally. No network, wallets, private files or writes."""

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent


def count(value, minimum=0):
    if type(value) is not int or value < minimum:
        raise ValueError("Use whole numbers within the example's range")
    return value


def review(case):
    position, safe, status = case["position"], case["safe"], case["review"]
    total = count(position["total"], 1)
    after = count(position["tokenized"]) + count(position["tokenize_more"])
    if after > total:
        raise ValueError("Request exceeds the untokenized balance")
    issues = []
    if safe["signed"] is not True:
        issues.append("Check the executed SAFE.")
    if count(safe["agreed_usdc"], 1) != count(safe["received_usdc"]):
        issues.append("Reconcile the reported amount against the agreement.")
    if count(status["proposal_revision"], 1) != count(status["reviewed_revision"], 1):
        issues.append("Review the changed proposal again.")
    if status["payment_status"] != "confirmed":
        issues.append("Verify payment status before any retry.")
    return {
        "company": case["company"],
        "mode": "Illustration only. Human review required.",
        "projected_position": {
            "id": position["id"],
            "total": total,
            "tokenized": after,
            "untokenized": total - after,
        },
        "safe": "Track the agreement separately. No conversion modeled.",
        "open_checks": issues,
        "next": "Check class eligibility, source documents, payment network and approvals.",
    }


if __name__ == "__main__":
    print(json.dumps(review(json.loads((ROOT / "example.json").read_text())), indent=2))
