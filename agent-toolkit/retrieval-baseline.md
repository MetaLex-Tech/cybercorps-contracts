# Documentation search on December 15, 2026

Before the guide edits, the public GitBook MCP server returned the intended
app page first in 8 of 15 searches and in the first three hits in 10 of 15.
These are keyword checks against a chosen destination. A protocol guide
can still be relevant even if it misses the app page. The Law Firm Space
target was absent from the index at measurement time.

Run `python3 retrieval.py` again after publication and GitBook indexing.
Compare the first three section URLs, including repeated sections on one
page. Count a hit only when the page path matches after removing the
fragment. Exclude errors from the denominator. Confirm the published URL of
the new firm guide. These checks measure documentation retrieval only.

| Query | Intended app page | First hit | Target rank within three |
| --- | --- | --- | --- |
| SAFE USDC | cyberraise | [ace](https://docs.metalex.tech/using-the-apps/ace#what-sets-an-ace-raise-apart) | Miss |
| SAFE round | cyberraise | [run-a-cyberraise-round](https://docs.metalex.tech/building-on-the-protocol/how-to/run-a-cyberraise-round) | Miss |
| ticket by ticket | cyberraise | [cyberraise](https://docs.metalex.tech/using-the-apps/cyberraise#choose-ticket-by-ticket-or-a-structured-round) | 1 |
| USDC formation | formation | [integrate-from-frontend](https://docs.metalex.tech/building-on-the-protocol/how-to/integrate-from-frontend#batch-the-formation-fee-and-deployment-with-multicall3) | 3 |
| Delaware incorporation | formation | [company](https://docs.metalex.tech/using-the-apps/company#bring-an-existing-company-onchain) | Miss |
| import Carta | company/captable | [captable](https://docs.metalex.tech/using-the-apps/company/captable#import-a-cap-table) | 1 |
| tokenized and untokenized shares | company/captable | [captable](https://docs.metalex.tech/using-the-apps/company/captable#how-to-read-the-table) | 1 |
| tokenize part of a position | company/captable | [captable](https://docs.metalex.tech/using-the-apps/company/captable#tokenizing-part-of-a-position-v5-companies) | 1 |
| board consent | company/boardroom | [boardroom](https://docs.metalex.tech/using-the-apps/company/boardroom) | 1 |
| stockholder consent | company/boardroom | [sign-a-cyberagreement](https://docs.metalex.tech/building-on-the-protocol/how-to/sign-a-cyberagreement#id-1.-register-a-template) | Miss |
| MCP server | agentic-transactions | [documentation-status](https://docs.metalex.tech/building-on-the-protocol/reference/documentation-status#changes-since-october-27) | 3 |
| agentic transactions | agentic-transactions | [agentic-transactions](https://docs.metalex.tech/using-the-apps/agentic-transactions) | 1 |
| authorize exact revision | agentic-transactions | [agentic-transactions](https://docs.metalex.tech/using-the-apps/agentic-transactions) | 1 |
| email signatures | cybersign | [cybersign](https://docs.metalex.tech/using-the-apps/cybersign#send-a-document-for-signature) | 1 |
| law firm workspace | law-firms | [regulatory-context](https://docs.metalex.tech/how-cybercorps-works/regulatory-context#corporate-law) | Miss |

For a SAFE with USDC, the top hit concerned a community token. The new
cyberRaise section separates those workflows. The formation guide now
distinguishes a receipt from a filed certificate. The board guide explains
the two approving bodies. A new section in Agentic transactions separates
documentation access from app authorization. Actual post-publication ranks
remain unknown.
