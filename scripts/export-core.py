"""Export only the Go source distribution to a NEW local directory. No Git history."""
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parents[1] / "mobile"
target = Path(sys.argv[1]).resolve()
target.mkdir(mode=0o700, exist_ok=False)
module = "github.com/vladzap2423/pingvela-core"
for name in ["bridge", "cmd/direct", "core", "history", "internal/contact", "internal/mediacache",
             "internal/phone", "internal/sqlfile", "internal/transfer", "internal/voice", "maxlocal", "walocal", "telegram"]:
    folder = root / name
    if folder.is_symlink() or not folder.resolve().is_relative_to(root):
        raise ValueError("unsafe source directory")
    (target / name).mkdir(parents=True)
    for item in sorted(folder.glob("*.go")):
        if item.is_symlink() or not re.fullmatch(r"[a-z0-9_]+\.go", item.name):
            raise ValueError("unexpected source path")
        dest = target / name / item.name
        dest.write_text(item.read_text().replace('"pingvela.local/mobile/', '"' + module + '/'))
for name in ["go.mod", "go.sum", "NOTICES.txt", "telegram/TDLib-LICENSE.txt", "CORE.md"]:
    item = root / name
    if item.is_symlink():
        raise ValueError("unsafe path")
    (target / ("README.md" if name == "CORE.md" else name)).write_text(
        item.read_text().replace("module pingvela.local/mobile\n", "module " + module + "\n"))
(target / ".gitignore").write_text("*\n!*/\n!*.go\n!go.mod\n!go.sum\n!NOTICES.txt\n!telegram/TDLib-LICENSE.txt\n!*.md\n!.gitignore\n")
