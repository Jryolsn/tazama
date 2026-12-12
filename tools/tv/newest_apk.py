"""Prints the download URL of the newest APK in a GitHub releases list (JSON on stdin).

argv[1] == "true" includes pre-releases. argv[2] is an optional regex the asset name must match;
releases without a match are skipped. Without it, prefers the armeabi-v7a APK (what a Chromecast
runs). Exits 1 if nothing matches.
"""
import json
import re
import sys

include_pre = len(sys.argv) > 1 and sys.argv[1] == "true"
pattern = re.compile(sys.argv[2]) if len(sys.argv) > 2 and sys.argv[2] else None
for release in json.load(sys.stdin):
    if release["draft"] or (release["prerelease"] and not include_pre):
        continue
    apks = [a for a in release["assets"] if a["name"].endswith(".apk")]
    if pattern:
        apks = [a for a in apks if pattern.search(a["name"])]
    else:
        apks = [a for a in apks if "armeabi-v7a" in a["name"]] or apks
    if apks:
        print(apks[0]["browser_download_url"])
        sys.exit(0)
sys.exit("No matching APK found in the releases.")
