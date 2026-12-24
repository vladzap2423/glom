"""Gather notices for the binary mobile artifacts from pinned, local dependencies."""
import subprocess
from pathlib import Path
import os

os.chdir(Path(__file__).parent)
def go(*args):
    return subprocess.check_output(['go', *args],text=True).strip()
deps = go('list','-deps','-f','{{if .Module}}{{.Module.Path}} {{.Module.Version}} {{.Module.Dir}}{{end}}','./bridge','golang.org/x/mobile/bind').splitlines()
notices = []
for item in ['Go '+go('env','GOVERSION')+' '+go('env','GOROOT'),*sorted(set(deps))]:
    if not item.strip() or item.startswith('pingvela.local/'): continue
    name,version,path=item.split(' ',2)
    root=Path(path)
    texts=[f for f in root.iterdir() if f.is_file() and f.name.lower().startswith(('license','notice','copying'))]
    if not texts: raise SystemExit('Missing license for '+name)
    notices.append(name+' '+version+'\n'+'\n'.join(f.read_text(errors='replace') for f in sorted(texts)))
Path('NOTICES.txt').write_text('\n\n'.join(notices))
