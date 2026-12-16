import unittest

from tool.check_release_readme import matches_release


class ReleaseReadmeTest(unittest.TestCase):
    def test_requires_matching_published_row(self):
        repository = "owner/apotek"
        tag = "v1.2.3"
        version = "1.2.3+4"
        published = f"[Terbit](https://github.com/{repository}/releases/tag/{tag})"
        row = f"| Patch | `v{version}` | {published} | Catatan |"
        self.assertTrue(matches_release(row, version, tag, repository))
        for readme in (
            row.replace(published, "Kandidat"),
            row.replace("tag/v1.2.3", "tag/v1.2.2"),
            row.replace("+4", "+5"),
            f"{row}\n{row}",
        ):
            self.assertFalse(matches_release(readme, version, tag, repository))

    def test_requires_the_tag_to_match_pubspec(self):
        self.assertFalse(matches_release("", "1.2.3+4", "v1.2.2", "owner/apotek"))
