import json
import unittest
from unittest.mock import patch

from retrieval import ENDPOINT, rank, read_workflow, results
from review import ROOT, review


class ReviewTests(unittest.TestCase):
    def setUp(self):
        self.case = json.loads((ROOT / "example.json").read_text())

    def test_conservation_and_no_safe_conversion(self):
        for extra in (0, 1, 250, 1750):
            self.case["position"]["tokenize_more"] = extra
            report = review(self.case)
            row = report["projected_position"]
            self.assertEqual(row["total"], 2000)
            self.assertEqual(row["tokenized"], 250 + extra)
            self.assertEqual(row["untokenized"], 1750 - extra)
            self.assertEqual(len(report["open_checks"]), 2)

    def test_reject_invalid_amounts(self):
        for value in (-1, 1751, True, 0.1, "250"):
            self.case["position"]["tokenize_more"] = value
            with self.assertRaises(ValueError):
                review(self.case)

    def test_payment_and_signature_are_independent(self):
        self.case["review"].update(reviewed_revision=2, payment_status="confirmed")
        self.case["safe"].update(signed=False, received_usdc=9000)
        issues = review(self.case)["open_checks"]
        self.assertEqual(len(issues), 2)
        self.assertIn("SAFE", issues[0])
        self.assertIn("amount", issues[1])


class DocumentationTests(unittest.TestCase):
    def test_matrix_matches_skills_and_endpoint(self):
        matrix = json.loads((ROOT / "capabilities.json").read_text())
        server = json.loads((ROOT / "server.json").read_text())
        self.assertEqual(matrix["server"], ENDPOINT)
        self.assertEqual(
            server["remotes"], [{"type": "streamable-http", "url": ENDPOINT}]
        )
        self.assertEqual(len(matrix["workflows"]), 5)
        for key, workflow in matrix["workflows"].items():
            skill = ROOT / "skills" / ("metalex-" + key) / "SKILL.md"
            self.assertIn(workflow["source"], skill.read_text())
            self.assertTrue(workflow["requires"] and workflow["stop"])

    def test_first_three_exact_document_hits(self):
        base = "Link: https://docs.metalex.tech/using-the-apps/"
        hits = results(
            "\n".join(base + x for x in ["ace", "cyberraise#test", "ace", "formation"])
        )
        self.assertEqual(rank(hits, "cyberraise"), 2)
        self.assertIsNone(rank(hits, "formation"))
        self.assertIsNone(rank(hits, "cyber"))

    @patch("retrieval.request")
    def test_public_page_lookup(self, request):
        request.side_effect = [
            {},
            None,
            {
                "tools": [
                    {"name": name, "annotations": {"readOnlyHint": True}}
                    for name in ("getPage", "searchDocumentation")
                ]
            },
            {"content": [{"type": "text", "text": "Example"}]},
        ]
        self.assertEqual(read_workflow("fundraising"), "Example")
        self.assertEqual(
            request.call_args.args[1],
            {
                "name": "getPage",
                "arguments": {
                    "url": "https://docs.metalex.tech/using-the-apps/cyberraise"
                },
            },
        )

    def test_no_arbitrary_url(self):
        with self.assertRaises(KeyError):
            read_workflow("https://example.org")
