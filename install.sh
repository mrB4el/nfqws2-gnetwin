#!/opt/bin/sh
# Gnetwin for nfqws2-keenetic. Run from a complete, downloaded file.
set -eu
umask 077
PATH=/opt/sbin:/opt/bin:/opt/usr/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
D=/opt/etc/gnetwin
N=/opt/etc/nfqws2
C=$N/nfqws2.conf
I=/opt/etc/init.d/S51nfqws2
G=/opt/etc/cron.1min/gnetwin
L=$N/lua/gnetwin.lua
A=$N/lists/ipset_google.list
S=GNET443
profile='--lua-init=@/opt/etc/nfqws2/lua/gnetwin.lua --filter-tcp=443 --ipset=/opt/etc/nfqws2/lists/ipset_google.list --out-range=a --payload=all --lua-desync=gnetwin:wsize=1:scale=1:forced_cutoff=tls_client_hello --payload=tls_client_hello --lua-desync=multidisorder:pos=1,midsld'
nets='172.217.0.0/16
173.194.0.0/16
74.125.0.0/16'
fail(){ echo "Gnetwin: $*" >&2; exit 1; }
ipt(){ iptables -w -t mangle "$@"; }
free(){ [ ! -e "$1" ] && [ ! -L "$1" ] || fail "Already exists: $1"; }
active(){
    p=$(cat /opt/var/run/nfqws2.pid) || return 1
    case $p in ''|*[!0-9]*) return 1;; esac
    args=$(tr '\000' '\n' < "/proc/$p/cmdline") || return 1
    printf '%s\n' "$args" | grep -Eq '^(.*/)?nfqws2$'
}
# Derive insertion point from the active chain, keeping policy RETURNs first.
detect(){
    data=$(ipt -S nfqws_post) || return 1
    parsed=$(printf '%s\n' "$data" | awk '
    $1=="-A" && $2=="nfqws_post" {
      pos++; wan=q=limit=ports=""
      if(!/ -p tcp / || !/ -j NFQUEUE / || !/ --queue-bypass/ || !/ --connbytes-dir original/ || !/ --connbytes-mode packets/ || !/ ! --mark 0x40000000\/0x40000000/) next
      for(i=1;i<NF;i++) {
        if($i=="-o") wan=$(i+1)
        if($i=="--queue-num") q=$(i+1)
        if($i=="--connbytes") limit=$(i+1)
        if($i=="--dports" || $i=="--dport") ports=$(i+1)
      }
      if(ports ~ /(^|,)443(,|$)/ && limit ~ /^1:[1-9][0-9]*$/ && q ~ /^[0-9]+$/ && wan ~ /^[a-zA-Z0-9][a-zA-Z0-9_.-]*$/) {
        split(limit,a,":"); print wan,q,a[2]+1,pos
      }
    }') || return 1
    set -- $parsed
    [ $# = 4 ] || return 1
    W=$1 Q=$2 B=$3 POS=$4
    [ -d "/sys/class/net/$W" ] && [ -d "/sys/class/net/$LAN" ] &&
    grep -Eq "^[[:space:]]*$Q[[:space:]]" /proc/net/netfilter/nfnetlink_queue &&
    printf '%s\n' "$args" | grep -Fxq -- "--qnum=$Q"
}
ready(){
    active && detect && [ "$W $Q $B" = "$(cat "$D/expected")" ] &&
    printf '%s\n' "$args" | grep -Fxq -- '--lua-desync=gnetwin:wsize=1:scale=1:forced_cutoff=tls_client_hello' &&
    printf '%s\n' "$args" | grep -Fxq -- "--ipset=$A"
}
rule(){
    chain=$1 idx=$2; shift 2
    if ipt -C "$chain" "$@" 2>/dev/null; then
        if [ "$mode" = remove ]; then ipt -D "$chain" "$@" || return 1; fi
    else
        case $mode in
            check) return 1;;
            add) ipt -I "$chain" "$idx" "$@" || return 1;;
        esac
    fi
    return 0
}
rules(){
    mode=$1
    rule PREROUTING 1 -i "$LAN" -p tcp --dport 443 -m set --match-set "$S" dst -m connskip --connskip 2147483647 -j PPE || return 1
    rule FORWARD 1 -o "$W" -p tcp --dport 443 -m set --match-set "$S" dst -m connskip --connskip 2147483647 -j PPE || return 1
    rule FORWARD 1 -i "$W" -p tcp --sport 443 -m set --match-set "$S" src -m connskip --connskip 2147483647 -j PPE || return 1
    rule nfqws_post "$POS" -o "$W" -p tcp --dport 443 -m mark ! --mark 0x40000000/0x40000000 -m set --match-set "$S" dst -m connbytes --connbytes "$B:" --connbytes-mode packets --connbytes-dir original -j NFQUEUE --queue-num "$Q" --queue-bypass
}
ensure(){
    if ! ipset list "$S" >/dev/null 2>&1; then ipset create "$S" hash:net; fi
    for n in $nets; do ipset test "$S" "$n" >/dev/null 2>&1 || ipset add "$S" "$n" -exist; done
    rules add
    rules check
}
remove_rules(){
    read -r W Q B < "$D/expected" || return 1
    POS=1
    rules remove || return 1
    if ipset list "$S" >/dev/null 2>&1; then ipset destroy "$S" || return 1; fi
    return 0
}
render(){
    awk -v p="$profile" '
    /^NFQWS_ARGS_CUSTOM=/ {
      if ($0 !~ /^NFQWS_ARGS_CUSTOM="[^"]*"$/ || ++seen>1) exit 2
      sub(/^NFQWS_ARGS_CUSTOM="/,""); sub(/"$/,"")
      if ($0 ~ /^[[:space:]]*--new/ || $0 ~ /--new[[:space:]]*$/) exit 2
      print "NFQWS_ARGS_CUSTOM=\"" p ($0 ~ /^[[:space:]]*$/ ? "" : " --new " $0) "\""; next
    } { print }
    END { if (!seen) print "NFQWS_ARGS_CUSTOM=\"" p "\"" }' "$C"
}
cron_ready(){
    cron_init=/opt/etc/init.d/S10cron
    if [ ! -x "$cron_init" ]; then
        [ "$action" = install ] || fail 'Entware cron missing: run install or opkg install cron'
        command -v opkg >/dev/null || fail 'Entware opkg missing; cannot install cron'
        echo 'Installing Entware cron for Gnet Guard...'
        (umask 022; opkg update) || fail 'opkg update failed; check Entware feeds and connectivity'
        (umask 022; opkg install cron) || fail 'opkg install cron failed; check Entware package conflicts'
        [ -x "$cron_init" ] || fail 'Missing executable /opt/etc/init.d/S10cron after opkg install cron'
    fi
    [ -d /opt/etc/cron.1min ] || fail 'Missing directory /opt/etc/cron.1min; check Entware cron installation'
    [ -x /opt/bin/run-parts ] || fail 'Missing /opt/bin/run-parts; check Entware cron installation'
    [ -r /opt/etc/crontab ] && awk '
        ($1=="*" || $1=="*/1") && $2=="*" && $3=="*" && $4=="*" && $5=="*" && $6=="root" &&
        ($7=="run-parts" || $7=="/opt/bin/run-parts") && ($8=="/opt/etc/cron.1min" || $8=="/opt/etc/cron.1min/") { found=1 }
        END { exit !found }' /opt/etc/crontab || fail 'Missing minute job in /opt/etc/crontab: * * * * * root /opt/bin/run-parts /opt/etc/cron.1min'
    if ! pidof cron >/dev/null 2>&1; then
        [ "$action" = install ] || fail 'Entware cron stopped: /opt/etc/init.d/S10cron start'
        echo 'Starting Entware cron...'
        (umask 022; "$cron_init" start) || fail 'S10cron start failed; check Entware logs'
        pidof cron >/dev/null 2>&1 || sleep 1
        pidof cron >/dev/null 2>&1 || fail 'cron not running; check ENABLED in /opt/etc/init.d/S10cron'
    fi
}
preflight(){
    for cmd in iptables ipset sha256sum awk grep tr pidof cp mv rm chmod cat date sleep; do
        command -v "$cmd" >/dev/null || fail "Missing command: $cmd (check Entware and PATH)"
    done
    [ -x "$I" ] && [ -f "$C" ] && [ ! -L "$C" ] && grep -q NFQWS_ARGS_CUSTOM "$I" || fail 'Unsupported init/config'
    for f in "$D" "$G" "$L" "$A" /opt/etc/cron.1min/gnet-guard /opt/etc/gnet/fw; do free "$f"; done
    if grep -q gnetwin "$C" || ipset list "$S" >/dev/null 2>&1; then fail 'Existing Gnetwin or ipset'; fi
    active && detect || fail 'Need one active compatible IPv4 TCP/443 queue and LAN'
    render >/dev/null || fail 'Unsupported NFQWS_ARGS_CUSTOM'
    /opt/bin/sh -n "$C"
    cron_ready
    echo "WAN=$W LAN=$LAN queue=$Q first=$B"
}
restore(){
    rm -f "$G" || return 1
    cleanup=0
    remove_rules || cleanup=1
    cp -p "$D/original" "$D/restore" && mv -f "$D/restore" "$C" || return 1
    (umask 022; "$I" restart) || return 1
    active || return 1
    [ "$cleanup" = 0 ] || return 1
    rm -f "$A" "$L" || return 1
    mv "$D" "$D.backup.$(date +%s).$$"
}
rollback=0
finish(){
    rc=$?; trap - EXIT INT TERM HUP
    if [ "$rollback" = 1 ]; then
        echo 'Installation failed; rolling back' >&2
        restore || echo "Manual recovery required: $D/original" >&2
    fi
    rmdir "$lock" || :
    exit "$rc"
}
main(){
    [ "$(id -u)" = 0 ] || fail 'Run as root on Keenetic/Entware'
    action=${1:-install}
    if [ "$action" = install ]; then [ -f "$0" ] || fail "Save installer to disk first"; fi
    lock=/tmp/gnetwin.lock
    mkdir "$lock" || fail 'Busy'
    trap finish EXIT
    trap 'exit 1' INT TERM HUP
    if pidof opkg >/dev/null 2>&1; then fail 'opkg busy'; fi
    LAN=${LAN:-br0}
    if [ -f "$D/lan" ]; then LAN=$(cat "$D/lan"); fi
    case $LAN in ''|-*|*[!a-zA-Z0-9_.-]*) fail 'Invalid LAN';; esac
    if [ -s "$D/installed" ]; then
        case $action in
            uninstall) sha256sum -c "$D/installed" || fail 'Files changed; merge backup manually'; restore || fail 'Manual recovery required'; return;;
            guard) if ! active; then pidof nfqws2 >/dev/null 2>&1 || remove_rules; return; fi;;
            install|status|check) :;;
            *) fail 'Unknown action';;
        esac
        ready || fail 'Profile or queue changed'
        case $action in install|check) cron_ready;; esac
        case $action in guard|install) ensure;; *) rules check || fail 'Rules missing';; esac
        for n in $nets; do ipset test "$S" "$n" >/dev/null 2>&1 || fail "Missing $n"; done
        [ "$action" = guard ] || echo "Gnetwin OK: $W $LAN queue=$Q TCP $B+"
        return 0
    fi
    case $action in check|install) preflight;; *) fail 'Not installed';; esac
    [ "$action" != check ] || return 0
    mkdir -m 700 "$D"
    cp -p "$C" "$D/original"
    echo "$W $Q $B" > "$D/expected"
    echo "$LAN" > "$D/lan"
    cp "$0" "$D/install.sh"
    chmod 600 "$D/install.sh"
    cp -p "$C" "$D/new"
    render > "$D/new"
    /opt/bin/sh -n "$D/new"
    rollback=1
    cat > "$L" <<'LUA'
function gnetwin(ctx,d)
 if not d.dis.tcp or not d.track then return end
 direction_cutoff_opposite(ctx,d)
 if not direction_check(d) then return end
 local st=d.track.lua_state
 if not st.gnetdelta and math.floor(d.dis.tcp.th_flags/2)%2==0 then return end
 if not st.gnetdelta then st.gnetdelta=math.max(0,(d.track.pos.direct.tcp.scale or 0)-1) end
 if st.gnetdone then
 d.dis.tcp.th_win=math.min(65535,d.dis.tcp.th_win*2^st.gnetdelta)
 return VERDICT_MODIFY end
 local changed=wsize_rewrite(d.dis,d.arg)
 if #d.dis.payload>0 and d.l7payload=='tls_client_hello' then st.gnetdone=true end
 if changed then return VERDICT_MODIFY end end
LUA
    printf '%s\n' "$nets" > "$A"
    chmod 644 "$A" "$L"
    mv "$D/new" "$C"
    (umask 022; "$I" restart)
    ready || fail 'Restart verification failed'
    ensure
    printf '%s\n' '#!/opt/bin/sh' 'exec /opt/bin/sh /opt/etc/gnetwin/install.sh guard' > "$G"
    chmod 755 "$G"
    sha256sum "$C" "$L" "$A" "$G" > "$D/manifest"
    mv "$D/manifest" "$D/installed"
    rollback=0
    echo "Gnetwin installed. Backup: $D/original"
}
main "$@"
