#!/usr/bin/env python3
"""Download NuGet packages and their dependencies from nuget.org into a flat folder.

Used to restore the .NET test suite on hosts where NuGet's HTTP client cannot
reach nuget.org directly (for example a sandbox that cannot resolve the local
domain name): the packages are fetched with plain HTTP and restored offline from
the folder this writes.

    python3 tools/nuget_feed.py <output-folder> Microsoft.NET.Test.Sdk@17.11.1 xunit@2.9.2
"""
import io
import os
import sys
import urllib.request
import xml.etree.ElementTree as ET
import zipfile

BASE = "https://api.nuget.org/v3-flatcontainer/"
PREFERRED = ("net9.0", "net8.0", "net7.0", "net6.0", "netstandard2.1", "netstandard2.0")

out = sys.argv[1]
seen = set()


def compatibility(tfm):
    t = (tfm or "").lower()
    if not t:
        return -1
    for i, p in enumerate(PREFERRED):
        if t == p or t.startswith(p):
            return i
    return -1


def fetch(pid, ver):
    key = (pid.lower(), ver.lower())
    if key in seen:
        return
    seen.add(key)
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, "%s.%s.nupkg" % key)
    if not (os.path.exists(path) and os.path.getsize(path) > 0):
        url = BASE + "%s/%s/%s.%s.nupkg" % (key[0], ver, key[0], ver)
        print("get", url, flush=True)
        data = urllib.request.urlopen(url, timeout=120).read()
        with open(path, "wb") as f:
            f.write(data)
    with zipfile.ZipFile(path) as z:
        nuspec = [n for n in z.namelist() if n.endswith(".nuspec")]
        if not nuspec:
            return
        root = ET.fromstring(z.read(nuspec[0]))
    ns = {"n": root.tag.split("}")[0].strip("{")} if root.tag.startswith("{") else {}
    deps = root.find("n:metadata/n:dependencies", ns) if ns else root.find("metadata/dependencies")
    if deps is None:
        return
    groups = deps.findall("n:group", ns) if ns else deps.findall("group")
    if not groups:
        groups = [deps]
    ranked = []
    for g in groups:
        score = compatibility(g.get("targetFramework"))
        ranked.append((score, g))
    ranked.sort(key=lambda r: r[0])
    chosen = [g for score, g in ranked if score >= 0]
    if not chosen:
        chosen = [ranked[0][1]]
    else:
        best = min(compatibility(g.get("targetFramework")) for g in chosen)
        chosen = [g for g in chosen if compatibility(g.get("targetFramework")) == best]
    for g in chosen:
        items = g.findall("n:dependency", ns) if ns else g.findall("dependency")
        for d in items:
            did = d.get("id")
            dv = (d.get("version") or "").strip()
            if not did or not dv:
                continue
            dv = dv.strip("[]()").split(",")[0].strip()
            fetch(did, dv)


for spec in sys.argv[2:]:
    if "@" in spec:
        pid, ver = spec.split("@", 1)
        fetch(pid, ver)
print("done", len(seen), "packages")
