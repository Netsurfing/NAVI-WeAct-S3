"""Build a small public release index without requiring API credentials in the app."""
import hashlib
import json
from pathlib import Path
import re
import sys
from urllib.parse import quote

version, *names = sys.argv[1:]
if not re.fullmatch(r"\d+\.\d+\.\d+", version) or len(names) != 4 or len(set(names)) != 4:
    raise ValueError("Expected a station version and four packages")
expected = {f"NAVI-S3-Flutter-{version}-Windows-x64.zip",
            f"NAVI-S3-Android-{version}-arm64.apk"}
firmware = [re.fullmatch(r"navi-weact-update-(\d+\.\d+\.\d+)\.bin", n) for n in names]
versions = [m[1] for m in firmware if m]
if len(versions) != 1 or set(names) != expected | {
    f"navi-weact-{kind}-{versions[0]}.bin" for kind in ("update", "first-install")
}:
    raise ValueError("Expected Windows, Android and matching WeAct update and first-install images")
base = f"https://github.com/Netsurfing/NAVI-WeAct-S3/releases/download/v{version}/"
assets = []
for name in names:
    if not re.fullmatch(r"[a-zA-Z0-9.+-]+", name):
        raise ValueError("Invalid asset name")
    path = Path(name)
    with path.open("rb") as src:
        digest = hashlib.file_digest(src, "sha256").hexdigest()
    assets.append(dict(name=name, size=path.stat().st_size, digest="sha256:" + digest,
                       browser_download_url=base + quote(name)))
manifest = dict(tag_name="v" + version, draft=False, prerelease=False, assets=assets)
Path("navi-release.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
