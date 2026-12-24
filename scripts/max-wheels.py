"""Extend the original Windows lock with CPython 3.12 wheels from PyPI."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import subprocess

root = Path(__file__).resolve().parents[1]
def extend(line):
    spec, digest = line.split(' --hash=sha256:')
    name, version = spec.split('==')
    meta = json.loads(subprocess.check_output(['curl','-fsSL','--retry','2', f'https://pypi.org/pypi/{name}/{version}/json']))
    if digest not in {f['digests']['sha256'] for f in meta['urls']}:
        raise ValueError(f'Original digest not found for {spec}')
    hashes = {digest}
    for asset in meta['urls']:
        wheel = asset['filename']
        if asset['yanked'] or not wheel.endswith('.whl') or '-cp312-' not in wheel:
            continue
        if ('manylinux' in wheel or 'macosx' in wheel) and wheel.endswith(('x86_64.whl','arm64.whl','aarch64.whl','universal2.whl')):
            hashes.add(asset['digests']['sha256'])
    return spec + ''.join(' --hash=sha256:' + h for h in sorted(hashes))
with ThreadPoolExecutor(5) as pool:
    lines = list(pool.map(extend, (root / 'max-requirements.lock').read_text().splitlines()))
(root / 'max-platforms.lock').write_text('\n'.join(lines) + '\n')
