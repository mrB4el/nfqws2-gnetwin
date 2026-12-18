"""Offline dry run with a trusted nfqws2-keenetic IPK (WSL, root for initgroups)."""
import gzip
from io import BytesIO
from pathlib import Path
import subprocess as sp
import sys
import tarfile
import tempfile

with tempfile.TemporaryDirectory() as d, tarfile.open(sys.argv[1]) as pkg:
    root = Path(d)
    root.chmod(0o755)
    (root/'opt/var/log').mkdir(parents=True)
    archive = pkg.extractfile('data.tar.gz')
    assert archive
    data = tarfile.open(fileobj=BytesIO(archive.read()))
    for item in data:
        if not item.isfile():
            continue
        target = root/item.name
        assert target.resolve().is_relative_to(root)
        stream = data.extractfile(item)
        assert stream
        content = stream.read()
        if target.suffix == '.gz':
            target = target.with_suffix('')
            content = gzip.decompress(content)
        target.parent.mkdir(parents=True,exist_ok=True)
        target.write_bytes(content)
    binary = root/'opt/tmp/nfqws2_binary/nfqws2-x86_64'
    binary.chmod(0o755)
    init = (root/'opt/etc/init.d/S51nfqws2').read_text()
    funcs = init[init.index('_startup_args()'):].split('\n}',1)[0]+'\n}\n'
    s = Path('install.sh').read_text()
    code = s.split('\nmain "$@"')[0]+"""
render > candidate || exit 1
cat > "$L" <<'END'
CODE
END
printf '%s\\n' "$nets" > "$A"
chmod 644 "$A" "$L"
CONFFILE=$C
. ./candidate
""".replace('CODE',s.split("<<'LUA'\n")[1].split('\nLUA\n')[0])+funcs+'\n_startup_args\n'
    args = sp.check_output(['sh','-c',code.replace('/opt/',d+'/opt/')],cwd=d,text=True).strip().replace('/opt/',d+'/opt/').replace(d+d+'/',d+'/').split()
    assert any(a.startswith('--lua-desync=gnetwin:') for a in args)
    sp.run([binary,'--dry-run',*args],cwd=d,check=True)
