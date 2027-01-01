"""Check the static page as served at either GitHub Pages base path."""

import unittest
from pathlib import Path
from urllib.parse import urljoin, urlsplit
from xml.etree import ElementTree

SITE = Path(__file__).resolve().parents[1] / "site"


def text(element):
    return " ".join("".join(element.itertext()).split())


class HomepageTests(unittest.TestCase):
    def setUp(self):
        self.page = ElementTree.parse(SITE / "index.html")
        self.main = self.page.find("body/main")
        self.assertIsNotNone(self.main)

    def test_homepage_branding(self):
        self.assertEqual(self.page.findtext("body/header/nav/a[@class='brand']"), "Gari")
        icon = self.main.find(".//img[@class='icon']").get("src")
        self.assertEqual(self.page.find(".//link[@rel='icon']").get("href"), icon)
        self.assertEqual((SITE / icon).read_bytes(), (SITE.parent / "Resources/AppIcon.png").read_bytes())

        stylesheet = self.page.find(".//link[@rel='stylesheet']").get("href")
        css = (SITE / stylesheet).read_text()
        for token in ("#faebd0", "#ff770f", "#33160c", "ui-rounded"):
            self.assertIn(token, css)

    def test_cleanup_overview(self):
        intro = text(self.main.find("section"))
        self.assertIn("open-source", self.page.findtext("head/title").lower())
        for term in ("Gari", "Mac", "cleanup", "View source", "Download for Mac"):
            self.assertIn(term, intro)

        findings = self.page.find(".//figure")
        self.assertIn("sample", text(findings.find("figcaption")).lower())
        description = findings.find(".//img").get("alt").lower()
        for term in ("duplicate", "largest first", "unchecked"):
            self.assertIn(term, description)
        content = text(self.main)
        self.assertRegex(content, r"confirm[^.]*Trash")
        backups = text(self.page.find(".//section[@id='backups']/div"))
        for term in ("caches", "logs", "dependencies", "Time Machine", "future backups", "stay on your Mac"):
            self.assertIn(term, backups)

    def test_release_and_repository(self):
        intro = text(self.main.find("section"))
        for term in ("Gari 0.1.1", "macOS 14+", "Intel", "Apple silicon"):
            self.assertIn(term, intro)
        links = {(text(a), a.get("href")) for a in self.page.iter("a")}
        for label, path in [
            ("Download for Mac", "/raw/68e5a2d374d907b1ab7bca32d33c8ea24c5849ca/releases/Gari-0.1.1-macOS-notarized.dmg"),
            ("View source", ""),
            ("Build from source", "#build-from-source"),
            ("GPLv3", "/blob/main/LICENSE"),
            ("Branding terms", "/blob/main/BRANDING.md"),
        ]:
            self.assertIn((label, "https://github.com/3den/gari" + path), links)

    def test_install_options(self):
        hero = self.main.find("section")
        self.assertIsNotNone(hero.find(".//a[@href='#install']"))
        install = self.main.find("section[@id='install']")
        download = hero.find(".//a[@class='download']").get("href")
        self.assertIn(download, [a.get("href") for a in install.iter("a")])
        self.assertEqual(install.findtext(".//code"), "brew install --cask 3den/tap/gari")
        self.assertIsNotNone(install.find(".//a[@href='https://github.com/3den/homebrew-tap']"))
        self.assertIn("same notarized app", text(install))
        readme = (SITE.parent / "README.md").read_text()
        self.assertIn(download, readme)
        self.assertIn(install.findtext(".//code"), readme)

    def test_site_paths(self):
        ids = {element.get("id") for element in self.page.iter()}
        for base in ("/gari/", "/"):
            for element in self.page.iter():
                link = element.get("href") or element.get("src")
                if not link or link.startswith("https://"):
                    continue
                url = urlsplit(urljoin(base, link))
                self.assertFalse(url.netloc)
                self.assertTrue(url.path.startswith(base), link)
                self.assertTrue((SITE / (url.path[len(base):] or "index.html")).is_file(), link)
                if url.fragment:
                    self.assertIn(url.fragment, ids)


if __name__ == "__main__":
    unittest.main()
