"""Run: python3 -m unittest tools/tv/test_newest_apk.py"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from newest_apk import pick  # noqa: E402

TV = r"^tazama-[0-9].*-armeabi-v7a\.apk$"


def asset(name):
    return {"name": name, "browser_download_url": f"https://example.invalid/{name}"}


def release(tag, published, names, pre=True, draft=False):
    return {"tag_name": tag, "published_at": published, "prerelease": pre, "draft": draft,
            "assets": [asset(n) for n in names]}


class PickTest(unittest.TestCase):
    def test_empty(self):
        self.assertIsNone(pick([], True, TV))

    def test_only_link_apk_is_never_picked(self):
        rel = release("v1", "2026-12-01T00:00:00Z", ["tazama-camera-1.3.1-dev-arm64-v8a.apk"])
        self.assertIsNone(pick([rel], True, TV))

    def test_picks_tv_apk_and_sums(self):
        rel = release("v1", "2026-12-01T00:00:00Z", [
            "tazama-camera-1.3.1-dev-arm64-v8a.apk", "tazama-1.3.1-dev-armeabi-v7a.apk", "SHA256SUMS"])
        url, sums = pick([rel], True, TV)
        self.assertTrue(url.endswith("/tazama-1.3.1-dev-armeabi-v7a.apk"))
        self.assertTrue(sums.endswith("/SHA256SUMS"))

    def test_newest_by_publish_time_not_list_order(self):
        old = release("v1", "2026-12-01T00:00:00Z", ["tazama-1.3.1-dev-armeabi-v7a.apk"])
        new = release("v2", "2026-12-02T00:00:00Z", ["tazama-1.3.2-dev-armeabi-v7a.apk"])
        url, sums = pick([old, new], True, TV)
        self.assertIn("1.3.2", url)
        self.assertEqual(sums, "")

    def test_skips_prerelease_and_draft(self):
        pre = release("v2", "2026-12-02T00:00:00Z", ["tazama-1.3.2-dev-armeabi-v7a.apk"])
        draft = release("v3", "2026-12-03T00:00:00Z", ["tazama-1.3.3-armeabi-v7a.apk"], pre=False, draft=True)
        stable = release("v1", "2026-12-01T00:00:00Z", ["tazama-1.3.1-armeabi-v7a.apk"], pre=False)
        url, _ = pick([pre, draft, stable], False, TV)
        self.assertIn("1.3.1", url)

    def test_without_pattern_prefers_v7a(self):
        two = release("v1", "2026-12-01T00:00:00Z", ["a-arm64-v8a.apk", "a-armeabi-v7a.apk"])
        self.assertTrue(pick([two], True)[0].endswith("/a-armeabi-v7a.apk"))
        one = release("v1", "2026-12-01T00:00:00Z", ["castfix.apk"])
        self.assertTrue(pick([one], True)[0].endswith("/castfix.apk"))


if __name__ == "__main__":
    unittest.main()
