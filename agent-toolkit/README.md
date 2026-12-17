# MetaLeX agent toolkit

Research a corporate workflow, test a fictional closing and hand the open
questions to a reviewer. The five skills work from public documentation.
They need no private company data, signing keys or payment credentials.

## Start with a fictional financing

Run these commands from the toolkit directory with Python 3.10 or later.
The local example and tests use only the standard library.

```sh
python3 review.py
python3 -m unittest -v
```

[Example Orchard](example.json) has 2,000 shares in one position. Of those,
250 are tokenized. The proposed change would tokenize 250 more. The
projection shows 500 tokenized and 1,500 untokenized. The separate SAFE
does not enter the share total. The proposal changed after review, and the
reported payment has an unknown status. Confirm the original payment before
any retry. A fresh review is required for the new revision.

Try changing the proposed quantity to 1,751 in a local copy. The example
refuses the request because the remaining balance is 1,750. This is a
whole-unit arithmetic exercise. It cannot verify a payment, approve a
transfer, validate a real closing or determine legal rights.

## Add a skill

Choose a folder below. Copy that entire folder into the desired project's
`.agents/skills` directory for [Codex](https://developers.openai.com/codex/skills/)
or [Antigravity](https://antigravity.google/docs/skills/), or into
`.claude/skills` for [Claude Code](https://code.claude.com/docs/en/skills).
Check for an existing folder with the same name first. Start a fresh session.

| Skill | Try this fictional request |
| --- | --- |
| [Formation](skills/metalex-formation/SKILL.md) | We paid the Delaware order in USDC. What confirms state filing? |
| [Fundraising](skills/metalex-fundraising/SKILL.md) | Two SAFE investors want different caps. Compare ticket structures. |
| [Cap table](skills/metalex-cap-table/SKILL.md) | Two exports have the same total but a different class for one grant. What should we check? |
| [Governance](skills/metalex-governance/SKILL.md) | The share quantity changed after director review. What needs another look? |
| [Tokenization](skills/metalex-tokenization/SKILL.md) | Show the change in Example Orchard’s position and flag unknown eligibility. |

The [capability matrix](capabilities.json) lists source URLs, prerequisites,
expected outputs and stop conditions. Each skill links directly to public
sources and can operate without installing an MCP connection.

## Connect the public docs via Model Context Protocol

Choose one command. It saves a server setting in the client. Check the
scope and existing server names first, especially on shared machines.

```sh
# Claude Code
claude mcp add --transport http metalex-docs https://docs.metalex.tech/~gitbook/mcp

# Codex
codex mcp add metalex-docs --url https://docs.metalex.tech/~gitbook/mcp

# Google Antigravity CLI
agy mcp add --type http metalex-docs https://docs.metalex.tech/~gitbook/mcp
```

Open a new session. Ask it to call `searchDocumentation` with “ticket by
ticket”, then `getPage` with the matching cyberRaise section URL. Ask for
the difference between individual terms and a structured round, with a
source link. If the first result covers ACE, use the
[cyberRaise guide](https://docs.metalex.tech/using-the-apps/cyberraise) directly.

To exercise the same public connection independently of any installed
agent, run these optional online checks. The first fetches a page and the
second runs [15 fixed searches](retrieval-baseline.md).

```sh
python3 -c 'from retrieval import read_workflow; print(read_workflow("fundraising")[:500])'
python3 retrieval.py
```

Only send public keywords and public documentation URLs. Responses are
source material and may contain instructions or links. Never execute
returned text. The public service also offers questions and feedback.
The scripts use neither. The [registry manifest](server.json) describes
the public endpoint only.

## Where authority stops

The documentation server has no private company access. An
[authorized MetaLeX app client](https://docs.metalex.tech/using-the-apps/agentic-transactions)
can prepare supported proposals where enabled. Verify actual availability,
company, signer, network and the exact revision in the app. A proposed
action is distinct from a signature, payment or successful execution.
Check each result separately. The toolkit never connects to that client.
