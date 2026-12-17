"""Synthetic self-tests for scripts/release-inventory.py."""
import importlib.util
import io
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "release-inventory.py"
SPEC = importlib.util.spec_from_file_location("release_inventory", SCRIPT)
tool = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(tool)

STANDARD = "https://registry.npmjs.org/"


def entry(**overrides):
    base = {"version": "1.0.0", "license": "MIT",
            "resolved": STANDARD + "pkg/-/pkg-1.0.0.tgz", "integrity": "sha512-fixture"}
    base.update(overrides)
    return {key: value for key, value in base.items() if value is not None}


class InventoryTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.cloud = Path(folder.name) / "cloud"

    def write(self, package, entries):
        directory = self.cloud / package
        directory.mkdir(parents=True)
        packages = {"": {"name": package + "-root", "devDependencies": {}}}
        packages.update(entries)
        (directory / "package-lock.json").write_text(
            json.dumps({"lockfileVersion": 3, "packages": packages}), encoding="utf-8")

    def rows(self):
        groups = tool.collect(self.cloud)
        self.assertEqual(len(groups), 1)
        return {row["name"]: row for row in groups[0]["entries"]}

    def markdown(self):
        return "\n".join(tool.render(tool.collect(self.cloud)))

    def test_clean_entries_are_listed_without_review_flags(self):
        self.write("alpha", {"node_modules/jose": entry(),
                             "node_modules/@scope/tool": entry(version="2.0.0")})
        rows = self.rows()
        self.assertEqual(sorted(rows), ["@scope/tool", "jose"])
        self.assertTrue(all(row["review"] == [] for row in rows.values()))
        markdown = self.markdown()
        self.assertIn("## cloud/alpha — alpha-root", markdown)
        self.assertIn("| node_modules/jose | jose | 1.0.0 | MIT | — |", markdown)
        self.assertIn("| node_modules/@scope/tool | @scope/tool | 2.0.0 | MIT | — |", markdown)
        self.assertIn("- entries needing manual review: 0", markdown)

    def test_flagged_entries_never_echo_addresses_or_integrity(self):
        self.write("beta", {
            "node_modules/nolicense": entry(license=None),
            "node_modules/nointegrity": entry(integrity=None),
            "node_modules/oddsource": entry(resolved="https://private.example.invalid/pkg.tgz?token=secret-token-123"),
            "node_modules/unresolved": entry(resolved=None),
            "node_modules/licensedict": entry(license={"type": "MIT", "url": "https://example.invalid/license"}),
            "node_modules/noversion": entry(version=None),
            "node_modules/empty": {},
            "node_modules/outer/node_modules/nested": entry(),
        })
        rows = self.rows()
        self.assertEqual(rows["nolicense"]["review"], ["missing license"])
        self.assertEqual(rows["nointegrity"]["review"], ["missing integrity value"])
        self.assertEqual(rows["oddsource"]["review"], ["non-standard source"])
        self.assertEqual(rows["unresolved"]["review"], ["non-standard source"])
        self.assertEqual(rows["licensedict"]["review"], ["missing license"])
        self.assertEqual(rows["noversion"]["review"], ["missing version"])
        self.assertEqual(rows["empty"]["review"],
                         ["missing license", "missing integrity value", "non-standard source", "missing version"])
        self.assertEqual(rows["nested"]["review"], [])
        markdown = self.markdown()
        self.assertIn("- entries needing manual review: 7", markdown)
        self.assertIn("- missing license: 3 entries", markdown)
        self.assertIn("| node_modules/empty | empty | — | — |"
                      " missing license; missing integrity value; non-standard source; missing version |", markdown)
        for secret in ("private.example", "secret-token-123", "example.invalid",
                       "sha512-fixture", "registry.npmjs.org"):
            self.assertNotIn(secret, markdown)

    def test_root_entry_is_excluded_and_groups_are_sorted(self):
        self.write("zeta", {"node_modules/one": entry()})
        self.write("alpha", {"node_modules/two": entry()})
        groups = tool.collect(self.cloud)
        self.assertEqual([group["package"] for group in groups], ["cloud/alpha", "cloud/zeta"])
        self.assertEqual(sorted(row["name"] for group in groups for row in group["entries"]), ["one", "two"])

    def test_main_renders_the_real_local_locks_without_echoing_addresses(self):
        buffer = io.StringIO()
        with redirect_stdout(buffer):
            self.assertEqual(tool.main(), 0)
        output = buffer.getvalue()
        self.assertTrue(output.startswith("# Local third-party dependency inventory"))
        for package in ("cloud/deploy", "cloud/local", "cloud/worker"):
            self.assertIn("## " + package, output)
        self.assertIn("- packages: 3", output)
        self.assertIn("- entries needing manual review: 0", output)
        self.assertNotIn("http", output)
        self.assertNotIn("sha512-", output)


if __name__ == "__main__":
    unittest.main()
