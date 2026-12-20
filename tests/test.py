from pathlib import Path
import subprocess as sp
import tempfile

src = Path('install.sh')
assert src.exists(), 'standalone installer missing'
with tempfile.TemporaryDirectory() as directory:
    top = Path(directory)
    opt = top/'opt'
    conf = opt/'etc/nfqws2/nfqws2.conf'
    for sub in ['bin','etc/init.d','etc/cron.1min','etc/nfqws2/lua','etc/nfqws2/lists','var/run']:
        (opt/sub).mkdir(parents=True,exist_ok=True)
    (opt/'bin/sh').symlink_to('/bin/sh')
    def exe(name, body):
        file = opt/name
        file.write_text('#!/bin/sh\n'+body+'\n')
        file.chmod(0o755)
    def call(action, ok=True):
        result = sp.run(['sh','install.sh',action],cwd=top,capture_output=True,text=True)
        assert (result.returncode == 0) == ok,(action,result)
    source = src.read_text().replace('/tmp/',directory+'/tmp/').replace('/opt/',str(opt)+'/').replace('/proc/',directory+'/proc/').replace('/sys/',directory+'/sys/')
    (top/'install.sh').write_text(source)
    (top/'tmp').mkdir()
    for dev in ['ppp0','br0']:
        (top/'sys/class/net'/dev).mkdir(parents=True)
    (top/'proc/net/netfilter').mkdir(parents=True)
    (top/'proc/net/netfilter/nfnetlink_queue').write_text(' 401 1 0\n')
    (top/'proc/123').mkdir()
    (opt/'var/run/nfqws2.pid').write_text('123\n')
    (opt/'etc/crontab').write_text('* * * * * root run-parts '+str(opt)+'/etc/cron.1min\n')
    exe('bin/id','echo 0')
    exe('bin/pidof','case "$1" in cron) test -f running;; crond|opkg) exit 1;; esac')
    exe('bin/run-parts','exit 0')
    exe('bin/opkg',f"""echo "$*" >> events
[ ! -e offline ] || exit 1
case "$*" in
update) exit 0;;
'install cron') mkdir -p {opt}/etc/cron.1min; cp -p init {opt}/etc/init.d/S10cron;;
*) exit 1;; esac""")
    exe('etc/init.d/S10cron','[ "$1" = start ] || exit 1; echo start >> events; touch running')
    init=opt/'etc/init.d/S10cron'
    init.rename(top/'init')
    (opt/'etc/cron.1min').rmdir()
    exe('etc/init.d/S51nfqws2',f"""# NFQWS_ARGS_CUSTOM
. {conf}
printf '%s\\000' nfqws2 --qnum=401 $NFQWS_ARGS_CUSTOM > {top}/proc/123/cmdline
[ ! -f fail ] || ! grep -q gnetwin {conf}""")
    exe('bin/iptables',r"""shift 3
case $1 in
-S) echo '-A nfqws_post -o ppp0 -p tcp -m multiport --dports 80,443 -m mark ! --mark 0x40000000/0x40000000 -m connbytes --connbytes 1:15 --connbytes-mode packets --connbytes-dir original -j NFQUEUE --queue-num 401 --queue-bypass'; cat rules;;
-C) shift; grep -Fxq -- "-A $*" rules;;
-I) chain=$2; shift 3; echo "-A $chain $*" >> rules;;
-D) shift; grep -Fxv -- "-A $*" rules > next; mv next rules;;
*) exit 1;; esac""")
    exe('bin/ipset',r"""case $1 in
list) test -f set && cat set;;
create) touch set;;
add) echo "$3" >> set;;
test) grep -Fxq "$3" set;;
destroy) rm -f set;; esac""")
    original='ISP_INTERFACE="ppp0"\nNFQUEUE_NUM=401\nNFQWS_ARGS_CUSTOM="--filter-tcp=80"\n'
    conf.write_text(original)
    rules=top/'rules'
    rules.touch()
    sp.check_call([opt/'etc/init.d/S51nfqws2','restart'],cwd=top)
    events=top/'events'
    call('check',False)
    assert not events.exists()
    (top/'offline').touch()
    call('install',False)
    assert conf.read_text()==original and not (opt/'etc/gnetwin').exists()
    (top/'offline').unlink()
    call('install')
    assert events.read_text().splitlines()==['update','update','install cron','start']
    call('uninstall')
    (top/'running').unlink()
    events.unlink()
    call('check',False)
    assert not events.exists()
    assert conf.read_text()==original
    call('install')
    assert events.read_text().splitlines()==['start']
    call('check')
    cron=opt/'etc/crontab'
    cron.write_text('# */1 * * * * root '+str(opt)+'/bin/run-parts '+str(opt)+'/etc/cron.1min\n')
    call('install',False)
    assert cron.read_text().startswith('#')
    cron.write_text(cron.read_text()[2:])
    call('check')
    assert '--new --filter-tcp=80' in conf.read_text()
    assert '--connbytes 16:' in rules.read_text()
    call('install')
    assert len(rules.read_text().splitlines())==4
    rules.write_text('')
    call('guard')
    assert len(rules.read_text().splitlines())==4
    call('status')
    (top/'set').write_text('')
    call('status',False)
    call('guard')
    call('status')
    conf.write_text(conf.read_text()+'# edit\n')
    call('uninstall',False)
    conf.write_text(conf.read_text().removesuffix('# edit\n'))
    call('uninstall')
    assert not rules.read_text() and conf.read_text()==original
    (top/'fail').touch()
    call('install',False)
    assert conf.read_text()==original
    assert events.read_text().splitlines()==['start']
    print('PASS: cron bootstrap, offline, start, crontab, check, install, repeat, recovery, status, uninstall, rollback')
