"""Build the redistributable archive from an explicit list of release files."""
import hashlib
import os
from pathlib import Path
import re
import stat
import xml.etree.ElementTree as ET
from zipfile import ZipFile, ZipInfo, ZIP_STORED

ROOT = Path(__file__).resolve().parents[1]
DIST = ROOT / "dist"
FILES = (
    "README.md",
    "ReplayFiles.cmd",
    "ReplayFiles.ps1",
    "replay_studio/main.lua",
    "replay_studio/metadata.xml",
    "replay_studio/resources/gfx/replay_studio/panel.anm2",
    "replay_studio/resources/gfx/replay_studio/pixel.png",
    "replay_studio/scripts/replay_studio/archive.lua",
    "replay_studio/scripts/replay_studio/tape.lua",
    "replay_studio/scripts/replay_studio/ui.lua",
)


def payload(name: str) -> bytes:
    path = ROOT / name
    if not path.is_file() or path.is_symlink() or not path.resolve().is_relative_to(ROOT):
        raise ValueError(f"Missing or unsafe release file: {name}")
    data = path.read_bytes()
    if not data:
        raise ValueError(f"Empty release file: {name}")
    if name.endswith(".png"):
        if not data.startswith(b"\x89PNG\r\n\x1a\n"):
            raise ValueError(f"Invalid PNG: {name}")
        return data
    text = data.decode("utf-8-sig").replace("\r\n", "\n")
    if name.endswith(".cmd"):
        text = text.replace("\n", "\r\n")
    return text.encode("utf-8")


def main() -> None:
    mod = ROOT / "replay_studio"
    meta = ET.parse(mod / "metadata.xml")
    version = meta.findtext("version", "")
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Use a three-part version in metadata.xml")
    if meta.findtext("directory") != mod.name:
        raise ValueError("The mod directory must match metadata.xml")
    panel = ET.parse(mod / "resources/gfx/replay_studio/panel.anm2")
    if panel.findtext(".//Spritesheet") is None or panel.find(".//Spritesheet").get("Path") != "pixel.png":
        raise ValueError("Unexpected panel sprite")
    tag = "v" + version
    if os.getenv("GITHUB_REF_TYPE") == "tag" and os.getenv("GITHUB_REF_NAME") != tag:
        raise ValueError("Git tag and metadata.xml disagree")

    DIST.mkdir(exist_ok=True)
    archive = DIST / f"ReplayStudio-{tag}.zip"
    # Stable metadata and uncompressed entries make the bytes independent of
    # the checkout OS, timestamps, user umask and local zlib version.
    with ZipFile(archive, "w") as target:
        for name in FILES:
            entry = ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = (stat.S_IFREG | 0o644) << 16
            entry.compress_type = ZIP_STORED
            target.writestr(entry, payload(name))
    with ZipFile(archive) as result:
        if result.testzip() is not None or result.namelist() != list(FILES):
            raise ValueError("Invalid release archive")
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    (DIST / "SHA256SUMS.txt").write_bytes(f"{digest}  {archive.name}\n".encode("ascii"))
    print(f"{archive.name}  {digest}")
    if os.getenv("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
            print(f"tag={tag}", file=output)
            print(f"archive={archive.name}", file=output)


if __name__ == "__main__":
    main()
