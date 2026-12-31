"""Checks how check_site.py handles local links, assets and anchors in the built site.
"""
from pathlib import Path
import tempfile
import unittest

from check_site import check_site


class SiteChecks(unittest.TestCase):
    def test_site_checker_rejects_missing_assets_and_anchors(self):
        with tempfile.TemporaryDirectory() as directory:
            site = Path(directory)
            (site / "index.html").write_text('<a href="/Signet/guide/#works">Read</a><img src="/Signet/logo.svg">', encoding="utf-8")
            (site / "guide").mkdir()
            (site / "guide" / "index.html").write_text('<h1 id="works">Works</h1>', encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "missing target"):
                check_site(site, base="/Signet/")
            (site / "logo.svg").write_text('<svg/>', encoding="utf-8")
            self.assertEqual(check_site(site, base="/Signet/"), (2, 2))
            (site / "guide" / "index.html").write_text('<h1 id="renamed">Renamed</h1>', encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "missing anchor"):
                check_site(site, base="/Signet/")

    def test_root_deployment_checks_custom_domain_assets(self):
        with tempfile.TemporaryDirectory() as directory:
            site = Path(directory)
            (site / "index.html").write_text(
                '<link rel="stylesheet" href="https://signet.ericplane.dev/_astro/site.css">'
                '<script src="/_astro/site.js"></script><img src="assets/logo.svg">'
                '<a href="https://example.com/elsewhere/">External</a>', encoding="utf-8")
            (site / "_astro").mkdir()
            (site / "assets").mkdir()
            (site / "_astro/site.js").write_text("", encoding="utf-8")
            (site / "assets/logo.svg").write_text("<svg/>", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "missing target: https://signet.ericplane.dev/_astro/site.css"):
                check_site(site)
            (site / "_astro/site.css").write_text("", encoding="utf-8")
            self.assertEqual(check_site(site), (1, 3))

    def test_root_deployment_rejects_stale_repository_prefix(self):
        with tempfile.TemporaryDirectory() as directory:
            site = Path(directory)
            (site / "index.html").write_text('<link rel="stylesheet" href="/Signet/site.css">', encoding="utf-8")
            (site / "site.css").write_text("", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "missing target: /Signet/site.css"):
                check_site(site)
            self.assertEqual(check_site(site, base="/Signet/", origin="https://ericplane.github.io"), (1, 1))

    def test_duplicate_anchor_ids_fail(self):
        with tempfile.TemporaryDirectory() as directory:
            site = Path(directory)
            (site / "index.html").write_text('<h2 id="a"></h2><h2 id="a"></h2>', encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "duplicate anchor"):
                check_site(site)


if __name__ == "__main__":
    unittest.main(verbosity=2)
