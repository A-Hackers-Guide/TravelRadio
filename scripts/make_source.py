#!/usr/bin/env python3
"""Writes apps.json (AltStore / SideStore / SideHub source) for the current version."""
import json, os, re, sys, datetime
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
version = re.search(r'MARKETING_VERSION: "([^"]+)"', open(os.path.join(root, "project.yml")).read()).group(1)
notes = sys.argv[1] if len(sys.argv) > 1 else f"TravelRadio {version}"
ipa = os.path.join(root, "dist", "TravelRadio.ipa")
size = os.path.getsize(ipa) if os.path.exists(ipa) else 0
base = "https://github.com/A-Hackers-Guide/TravelRadio"
raw = "https://raw.githubusercontent.com/A-Hackers-Guide/TravelRadio/main"
path = os.path.join(root, "apps.json")
old = json.load(open(path)) if os.path.exists(path) else None
versions = [v for v in (old["apps"][0]["versions"] if old else []) if v["version"] != version]
versions.insert(0, {
    "version": version,
    "date": datetime.date.today().isoformat(),
    "localizedDescription": notes,
    "downloadURL": f"{base}/releases/download/v{version}/TravelRadio.ipa",
    "size": size,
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
            "entitlements": [],
            "privacy": {
                "NSLocationWhenInUseUsageDescription": "TravelRadio uses your location to find the AM and FM stations broadcasting around you."
            },
        },
    }],
    "news": [],
}
json.dump(src, open(path, "w"), indent=2)
print("apps.json ->", version, size)
