#!/usr/bin/env python3
"""Unit tests for .github/scripts/verify_community_nodes.py."""

from __future__ import annotations

import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import verify_community_nodes as vcn  # noqa: E402


class VerifyCommunityNodesTest(unittest.TestCase):
    def test_valid_wss_urls(self) -> None:
        valid_urls = [
            "wss://my.hc1node.com:35998",
            "wss://node.zenonhub.io:35998",
            "wss://node.atsocy.com:35998",
            "wss://1.2.3.4:35998",
            "wss://[2001:db8::1]:443",
            "wss://node-1.example.org:65535",
            "wss://UPPER.EXAMPLE.COM:1",
        ]
        for url in valid_urls:
            with self.subTest(url=url):
                self.assertIsNone(vcn.validate_community_node_url(url))

    def test_rejects_ws_and_malformed_urls(self) -> None:
        invalid_urls = [
            "",
            "   ",
            " wss://my.hc1node.com:35998",
            "wss://my.hc1node.com:35998 ",
            "WSS://my.hc1node.com:35998",
            "Wss://my.hc1node.com:35998",
            "ws://my.hc1node.com:35998",
            "ws://127.0.0.1:35998",
            "ws://localhost:35998",
            "ws://[::1]:35998",
            "https://my.hc1node.com:35998",
            "wss://my.hc1node.com",
            "wss://my.hc1node.com:",
            "wss://my.hc1node.com:0",
            "wss://my.hc1node.com:65536",
            "wss://my.hc1node.com:035998",
            "wss://my.hc1node.com:abc",
            "wss://user:pass@my.hc1node.com:35998",
            "wss://@my.hc1node.com:35998",
            "wss://my.hc1node.com:35998/",
            "wss://my.hc1node.com:35998/rpc",
            "wss://my.hc1node.com:35998?",
            "wss://my.hc1node.com:35998?token=secret",
            "wss://my.hc1node.com:35998#",
            "wss://my.hc1node.com:35998#frag",
            "wss://999.1.1.1:35998",
            "wss://1.2.3:35998",
            "wss://01.2.3.4:35998",
            "wss://bad_host.example:35998",
            "wss://-leading-dash.example:35998",
            "wss://2001:db8::1:35998",
            "wss://[2001:db8::1%eth0]:35998",
            "wss://[not-ipv6]:35998",
            "wss://:35998",
            123,
            None,
        ]
        for url in invalid_urls:
            with self.subTest(url=url):
                self.assertIsNotNone(vcn.validate_community_node_url(url))

    def test_validate_data_checks_structure_and_duplicates(self) -> None:
        self.assertTrue(vcn.validate_community_nodes_data({}))
        self.assertTrue(vcn.validate_community_nodes_data([]))
        self.assertTrue(
            vcn.validate_community_nodes_data(
                [
                    "wss://node.example.com:35998",
                    "wss://NODE.EXAMPLE.COM:35998",
                ]
            )
        )
        self.assertEqual(
            vcn.validate_community_nodes_data(
                [
                    "wss://a.example.com:35998",
                    "wss://b.example.com:35998",
                ]
            ),
            [],
        )

    def test_cli_validates_file_and_returns_exit_codes(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            valid_file = Path(tmpdir) / "valid.json"
            valid_file.write_text(
                json.dumps(["wss://a.example.com:35998"]), encoding="utf-8"
            )
            self.assertEqual(vcn.main(["--path", str(valid_file)]), 0)

            invalid_file = Path(tmpdir) / "invalid.json"
            invalid_file.write_text(
                json.dumps(["ws://1.2.3.4:35998"]), encoding="utf-8"
            )
            self.assertEqual(vcn.main(["--path", str(invalid_file)]), 1)

            bad_json = Path(tmpdir) / "bad.json"
            bad_json.write_text("{not json", encoding="utf-8")
            self.assertEqual(vcn.main(["--path", str(bad_json)]), 1)

    def test_repo_community_nodes_asset_is_valid(self) -> None:
        repo_root = Path(__file__).resolve().parents[2]
        asset_path = repo_root / "assets" / "community-nodes.json"
        self.assertEqual(vcn.validate_community_nodes_file(asset_path), [])


if __name__ == "__main__":
    unittest.main()
