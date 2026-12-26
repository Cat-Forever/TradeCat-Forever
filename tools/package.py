"""Create an installable TradeCat ZIP from the TOC. Python 3.9+, no dependencies."""

import re
from pathlib import Path, PurePosixPath
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[1]


def pack():
    toc = (ROOT / "TradeCat.toc").read_text(encoding="utf-8-sig")
    version = re.search(r"^## Version: ([0-9A-Za-z.-]+)$", toc, re.MULTILINE)
    if not version:
        raise ValueError("Missing or invalid TOC version")
    files = ["TradeCat.toc", "Cat.tga", "LICENSE", "README.md"]
    for line in toc.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        path = PurePosixPath(line.replace("\\", "/"))
        if path.suffix != ".lua" or path.is_absolute() or ".." in path.parts:
            raise ValueError(f"Unexpected TOC entry: {line}")
        files.append(path.as_posix())
    if len(set(files)) != len(files):
        raise ValueError("Duplicate TOC entry")
    for name in files:
        src = (ROOT / name).resolve(strict=True)
        if not src.is_relative_to(ROOT) or not src.is_file():
            raise ValueError(f"Invalid source: {name}")
    archive = ROOT / "dist" / f"TradeCat-{version[1]}-Forever.zip"
    archive.parent.mkdir(exist_ok=True)
    with ZipFile(archive, "w", compression=ZIP_DEFLATED, compresslevel=9) as output:
        for name in sorted(files):
            output.write(ROOT / name, "TradeCat/" + name)
    with ZipFile(archive) as result:
        if result.testzip() is not None:
            raise ValueError("Invalid ZIP")
    print(f"{archive.name}: {len(files)} files")


if __name__ == "__main__":
    pack()
