"""Check the first three hits for fixed public keywords on the MetaLeX docs MCP."""

import json
import re
from pathlib import Path
from urllib.parse import urlsplit
from urllib.request import Request, urlopen

ENDPOINT = "https://docs.metalex.tech/~gitbook/mcp"
CASES = {
    "SAFE USDC": "cyberraise",
    "SAFE round": "cyberraise",
    "ticket by ticket": "cyberraise",
    "USDC formation": "formation",
    "Delaware incorporation": "formation",
    "import Carta": "company/captable",
    "tokenized and untokenized shares": "company/captable",
    "tokenize part of a position": "company/captable",
    "board consent": "company/boardroom",
    "stockholder consent": "company/boardroom",
    "MCP server": "agentic-transactions",
    "agentic transactions": "agentic-transactions",
    "authorize exact revision": "agentic-transactions",
    "email signatures": "cybersign",
    "law firm workspace": "law-firms",
}


def request(method, params, call_id=None):
    body = {"jsonrpc": "2.0", "method": method, "params": params}
    if call_id is not None:
        body["id"] = call_id
    req = Request(
        ENDPOINT,
        json.dumps(body).encode(),
        headers={
            "Accept": "application/json, text/event-stream",
            "Content-Type": "application/json",
            "MCP-Protocol-Version": "2025-06-18",
        },
    )
    with urlopen(req, timeout=15) as response:
        if call_id is None:
            return
        raw = response.read().decode()
    data = next(
        (line[5:] for line in raw.splitlines() if line.startswith("data:")), raw
    )
    answer = json.loads(data)
    if (
        answer.get("id") != call_id
        or "result" not in answer
        or answer["result"].get("isError")
    ):
        raise ValueError("MCP request failed")
    return answer["result"]


def connect():
    request(
        "initialize",
        {
            "protocolVersion": "2025-06-18",
            "capabilities": {},
            "clientInfo": {"name": "metalex-docs-check", "version": "1.0.0"},
        },
        1,
    )
    request("notifications/initialized", {})
    tools = request("tools/list", {}, 2)["tools"]
    for name in ("searchDocumentation", "getPage"):
        if not any(
            t["name"] == name and t.get("annotations", {}).get("readOnlyHint")
            for t in tools
        ):
            raise ValueError(f"Missing read-only {name}")


def results(text):
    return re.findall(r"^Link: (https://docs\.metalex\.tech/\S+)", text, re.MULTILINE)[
        :3
    ]


def rank(links, target):
    path = "/using-the-apps/" + target
    return next(
        (i for i, url in enumerate(links, 1) if urlsplit(url).path.rstrip("/") == path),
        None,
    )


def read_workflow(name):
    """Fetch only the public page pinned in the local matrix."""
    data = json.loads(Path(__file__).with_name("capabilities.json").read_text())
    url = data["workflows"][name]["source"]
    if not url.startswith("https://docs.metalex.tech/using-the-apps/"):
        raise ValueError("Expected a public MetaLeX guide")
    connect()
    result = request("tools/call", {"name": "getPage", "arguments": {"url": url}}, 3)
    return "\n".join(
        item["text"] for item in result["content"] if item["type"] == "text"
    )


def main():
    connect()
    for i, (query, target) in enumerate(CASES.items(), 3):
        row = {"query": query, "target": target}
        try:
            response = request(
                "tools/call",
                {"name": "searchDocumentation", "arguments": {"query": query}},
                i,
            )
            text = "\n".join(
                item["text"] for item in response["content"] if item["type"] == "text"
            )
            links = results(text)
            if not links and "no results" not in text.lower():
                raise ValueError("Unreadable search results")
            row.update(links=links, rank=rank(links, target))
        except (OSError, KeyError, ValueError) as error:
            row["error"] = str(error)
        print(json.dumps(row), flush=True)


if __name__ == "__main__":
    main()
