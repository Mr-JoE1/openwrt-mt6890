#!/usr/bin/env python3
"""Publish the signed mt6890 core opkg feed as GitHub release assets.

The device (/etc/opkg/distfeeds.conf, mt6890_core) fetches
  https://github.com/Mr-JoE1/openwrt-mt6890/releases/download/<tag>/Packages.gz
  .../Packages.sig and .../<pkg>.ipk
so every file of bin/targets/mt6890/vk419/packages/ goes into the release as a
flat asset. The release for <tag> must already exist.

  GITHUB_TOKEN=... scripts/publish-feed.py --tag v3.2.1
  scripts/publish-feed.py --tag v3.2.1 --dry-run     (no token, no network)

Assets that already exist with the same size are skipped; an asset with a
different size is deleted and re-uploaded. The token is read from the
environment variable named by --token-env and is never printed.
python3 standard library only.
"""

import argparse
import json
import os
import sys
import urllib.error
import urllib.request

REPO = "Mr-JoE1/openwrt-mt6890"
API = "https://api.github.com"
DEFAULT_DIR = "bin/targets/mt6890/vk419/packages"
REQUIRED = ("Packages.gz", "Packages.sig")


class ApiError(Exception):
    pass


def api(method, url, token, data=None, ctype=None):
    """One GitHub API call; returns parsed JSON (or None for empty bodies)."""
    headers = {
        "Authorization": "Bearer " + token,
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "mt6890-publish-feed",
    }
    if ctype:
        headers["Content-Type"] = ctype
    req = urllib.request.Request(url, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=600) as resp:
            body = resp.read()
    except urllib.error.HTTPError as e:
        # status + GitHub's message only; never the request headers
        try:
            msg = json.loads(e.read().decode("utf-8", "replace")).get("message", "")
        except Exception:
            msg = ""
        raise ApiError("%s %s -> HTTP %d %s" % (method, url.split("?")[0], e.code, msg))
    except urllib.error.URLError as e:
        raise ApiError("%s %s -> %s" % (method, url.split("?")[0], e.reason))
    return json.loads(body.decode("utf-8")) if body else None


def list_files(directory):
    names = sorted(
        n for n in os.listdir(directory)
        if os.path.isfile(os.path.join(directory, n))
    )
    return [(n, os.path.getsize(os.path.join(directory, n))) for n in names]


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--tag", required=True, help="release tag, e.g. v3.2.1")
    ap.add_argument("--token-env", default="GITHUB_TOKEN",
                    help="name of the env var holding the token (default GITHUB_TOKEN)")
    ap.add_argument("--dir", default=DEFAULT_DIR,
                    help="feed directory (default %s)" % DEFAULT_DIR)
    ap.add_argument("--dry-run", action="store_true",
                    help="list what would be uploaded; no token, no network")
    args = ap.parse_args(argv)

    if not os.path.isdir(args.dir):
        print("error: not a directory: %s" % args.dir, file=sys.stderr)
        return 2
    files = list_files(args.dir)
    present = set(n for n, _ in files)
    missing = [n for n in REQUIRED if n not in present]
    if missing:
        print("error: %s missing from %s (build and sign the feed first)"
              % (", ".join(missing), args.dir), file=sys.stderr)
        return 2

    if args.dry_run:
        for name, size in files:
            print("would upload %s %d bytes" % (name, size))
        return 0

    token = os.environ.get(args.token_env, "")
    if not token:
        print("error: environment variable %s is empty or unset" % args.token_env,
              file=sys.stderr)
        return 2

    try:
        rel = api("GET", "%s/repos/%s/releases/tags/%s" % (API, REPO, args.tag), token)
        upload_url = rel["upload_url"].split("{")[0]
        existing = {}
        page = 1
        while True:
            assets = api("GET", "%s/repos/%s/releases/%d/assets?per_page=100&page=%d"
                         % (API, REPO, rel["id"], page), token)
            for a in assets:
                existing[a["name"]] = a
            if len(assets) < 100:
                break
            page += 1

        for name, size in files:
            old = existing.get(name)
            verb = "uploaded"
            if old is not None:
                if old.get("size") == size:
                    print("skipped  %s %d bytes (exists)" % (name, size))
                    continue
                api("DELETE", "%s/repos/%s/releases/assets/%d" % (API, REPO, old["id"]), token)
                verb = "replaced"
            with open(os.path.join(args.dir, name), "rb") as f:
                data = f.read()
            api("POST", "%s?name=%s" % (upload_url, urllib.request.quote(name)), token,
                data=data, ctype="application/octet-stream")
            print("%s %s %d bytes" % (verb, name, size))
    except ApiError as e:
        print("error: %s" % e, file=sys.stderr)
        return 1
    except (KeyError, TypeError) as e:
        print("error: unexpected API response (%s)" % type(e).__name__, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
