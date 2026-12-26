#!/usr/bin/env python3
"""Writes apps.json (AltStore / SideStore / SideHub source) for the current version."""
import json, os, re, sys, datetime, hashlib, plistlib, subprocess, zipfile
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
version = re.search(r'MARKETING_VERSION: "([^"]+)"', open(os.path.join(root, "project.yml")).read()).group(1)
notes = sys.argv[1] if len(sys.argv) > 1 else f"TravelRadio {version}"
ipa = os.path.join(root, "dist", "TravelRadio.ipa")
size = os.path.getsize(ipa) if os.path.exists(ipa) else 0

# What AltStore / SideStore verify before installing an update (VerifyAppOperation):
#   - CFBundleShortVersionString must equal "version", CFBundleVersion must equal "buildVersion"
#   - sha256 of the IPA must equal "sha256"
#   - every entitlement and every *UsageDescription key in the app must be listed in appPermissions,
#     otherwise the install fails with "undeclared permissions".
# So read all of that straight from the IPA instead of typing it by hand.
if not os.path.exists(ipa):
    sys.exit("dist/TravelRadio.ipa is missing: run scripts/build_release.sh first")
sha256 = hashlib.sha256(open(ipa, "rb").read()).hexdigest()
with zipfile.ZipFile(ipa) as z:
    names = z.namelist()
    plists = [n for n in names if re.fullmatch(r"Payload/[^/]+\.app/(PlugIns/[^/]+\.appex/)?Info\.plist", n)]
    infos = [plistlib.loads(z.read(n)) for n in plists]
main = next(i for i in infos if i.get("CFBundlePackageType") == "APPL" or "CFBundleExecutable" in i)
if main["CFBundleShortVersionString"] != version:
    sys.exit(f"IPA is {main['CFBundleShortVersionString']} but project.yml says {version}: rebuild")
build = str(main["CFBundleVersion"])
privacy = {}
for info in infos:
    for k, v in info.items():
        if k.endswith("UsageDescription"):
            privacy[k] = v
entitlements = []
tmp = os.path.join(root, "build", "src-ipa")
subprocess.run(["rm", "-rf", tmp]); os.makedirs(tmp)
subprocess.run(["unzip", "-q", ipa, "-d", tmp], check=True)
app = next(os.path.join(tmp, "Payload", d) for d in os.listdir(os.path.join(tmp, "Payload")) if d.endswith(".app"))
out = subprocess.run(["codesign", "-d", "--entitlements", ":-", app], capture_output=True)
if out.returncode == 0 and out.stdout.strip():
    ents = plistlib.loads(out.stdout)
    entitlements = sorted(k for k in ents if k not in ("application-identifier", "com.apple.developer.team-identifier"))
base = "https://github.com/A-Hackers-Guide/TravelRadio"
raw = "https://raw.githubusercontent.com/A-Hackers-Guide/TravelRadio/main"
path = os.path.join(root, "apps.json")
old = json.load(open(path)) if os.path.exists(path) else None
prev = [v for v in (old["apps"][0]["versions"] if old else []) if v["version"] == version]
versions = [v for v in (old["apps"][0]["versions"] if old else []) if v["version"] != version]
versions.insert(0, {
    "version": version,
    "date": prev[0]["date"] if prev else datetime.date.today().isoformat(),
    "localizedDescription": notes,
    "downloadURL": f"{base}/releases/download/v{version}/TravelRadio.ipa",
    "buildVersion": build,
    "size": size,
    "sha256": sha256,
    "minOSVersion": "26.0",
})
src = {
    "name": "TravelRadio",
    "identifier": "com.ahackersguide.travelradio.source",
    "subtitle": "Every AM & FM station around you",
    "description": "Official source for TravelRadio.",
    "iconURL": f"{raw}/docs/icon.png",
    "website": base,
    "tintColor": "#F28C28",
    "apps": [{
        "name": "TravelRadio",
        "bundleIdentifier": "com.ahackersguide.travelradio",
        "developerName": "A-Hackers-Guide",
        "subtitle": "Every AM & FM station around you",
        "localizedDescription": "TravelRadio finds every licensed AM, FM, low-power FM and translator station around you using the FCC database, shows its call sign, frequency, power, tower location, coverage and more, and tunes it in over the internet. HD Radio subchannels, sister streams (like K-LOVE Christmas), song info with album art and music videos, a car-radio dial, playlists, a Radio Generator that learns a station's style and plays your playlist like it, a smart-splitting recorder, family filter, CarPlay, Wrapped, and road-trip auto refresh.",
        "iconURL": f"{raw}/docs/icon.png",
        "tintColor": "#F28C28",
        "category": "entertainment",
        "screenshotURLs": [],
        "versions": versions,
        "appPermissions": {
            "entitlements": entitlements,
            "privacy": privacy,
        },
    }],
    "news": [],
}
json.dump(src, open(path, "w"), indent=2)
print("apps.json ->", version, "build", build, size, "bytes", sha256[:12], "privacy:", sorted(privacy), "entitlements:", entitlements)
