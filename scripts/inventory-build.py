"""Build only the offline file signer. Never embed identities or account data."""
from pathlib import Path
import hashlib
import json
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
out = root / 'build' / 'inventory-tools'
env = dict(os.environ, GOPROXY='off', GOTOOLCHAIN='local', CGO_ENABLED='0',
           GOCACHE=str(root / 'build/go-cache'), GOFLAGS='', GOWORK='off')
sources = [root/'go.mod', *(sorted((root/'npc/inventory').glob('*.go')))]
digest = hashlib.sha256()
for source in sources:
    if not source.name.endswith('_test.go'):
        digest.update(str(source.relative_to(root)).encode()+b'\0'+source.read_bytes()+b'\0')
out.mkdir(parents=True, exist_ok=True)
manifest = {'source': digest.hexdigest(), 'compiler': subprocess.check_output(
    ['go','version'],cwd=root,env=env,text=True).strip(), 'targets': []}
with tempfile.TemporaryDirectory(dir=out) as tmp:
    for system in ['darwin','linux']:
        for arch in ['arm64','amd64']:
            name = f'inventory-{system}-{arch}'
            target = Path(tmp)/name
            subprocess.run(['go','build','-trimpath','-buildvcs=false','-o',target,'./npc/inventory'],
                           cwd=root,env=dict(env,GOOS=system,GOARCH=arch),check=True)
            info = subprocess.check_output(['go','version','-m',target],env=env,text=True)
            for field in [f'GOOS={system}', f'GOARCH={arch}', 'CGO_ENABLED=0']:
                if field not in info:
                    raise SystemExit('target metadata mismatch')
            manifest['targets'].append(dict(name=name, sha256=hashlib.sha256(target.read_bytes()).hexdigest()))
            target.replace(out/name)
            print('Verified',name)
    tmpfile = Path(tmp)/'manifest.json'
    tmpfile.write_text(json.dumps(manifest,indent=2)+'\n')
    tmpfile.replace(out/'manifest.json')
