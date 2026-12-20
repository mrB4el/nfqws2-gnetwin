# Gnetwin for nfqws2-keenetic

[Русский](README.md) · **English**

[What Gnetwin does and when it helps](ABOUT_EN.md)

Gnetwin is an add-on for an existing nfqws2 installation on a Keenetic router running Entware. It aims to reduce stalls during large TCP downloads from Google CDN servers.

The standalone `install.sh` script leaves `S51nfqws2`, routing, DNS, domain lists, and QUIC settings unchanged. You do not need Git or Python on the router.

## Install with one command

If `/opt/etc/init.d/S10cron` is missing, `install` runs `opkg update` and `opkg install cron`. It starts Entware cron if stopped, enabling other scheduled jobs too. Package installation requires access to the Entware feeds. Neither rollback nor uninstall stops cron or removes the package.

`check` only inspects dependencies. If it reports missing or stopped cron, run `install`. If `/opt/etc/crontab` lacks an active `* * * * * root /opt/bin/run-parts /opt/etc/cron.1min` entry (`*/1` also works in the first field), review the schedule manually. The installer does not overwrite crontab or replace `ipset` or `iptables`.

Connect as root over SSH from your LAN. **Installation restarts nfqws2**, so choose a time when a brief interruption is acceptable. The router needs `mktemp` and `curl` with a trusted CA bundle.

```sh
(f=$(mktemp /tmp/gnetwin.XXXXXX) && trap 'rm -f "$f"' EXIT && curl -fsSL https://raw.githubusercontent.com/mrB4el/nfqws2-gnetwin/main/install.sh -o "$f" && /opt/bin/sh "$f" install)
```

- **Check compatibility first:** replace the final `install` with `check`.
- **Use a different LAN interface:** replace `/opt/bin/sh "$f" install` with `LAN=br1 /opt/bin/sh "$f" install`. The default is `br0`.
- **Pin a version:** `main` can change. For a reproducible installation, replace `main` in the URL with a verified commit SHA and review the script before running it.

The command downloads the entire script before executing it. Do not use `curl | sh`: Gnet Guard needs a copy of the installer on disk.

## Before installing: Google Play and YouTube

With the [stock nfqws2-keenetic 1.6.2 configuration](https://github.com/nfqws/nfqws2-keenetic/blob/v1.6.2/etc/nfqws2/nfqws2.conf), you usually only need to check the WAN and device policy. **Do not add the Gnetwin profile by hand.** Before editing a customized setup, back up `nfqws2.conf` and `lists/user.list`. The installer saves the configuration as it stands when you run it, not before your edits.

### 1. Check `/opt/etc/nfqws2/nfqws2.conf`

- Set `ISP_INTERFACE` to your actual WAN, for example `ISP_INTERFACE="eth3"`. Check that `POLICY_NAME` and `POLICY_EXCLUDE` allow nfqws2 to process traffic from the intended device. Do not copy another router’s interface or policy names.
- Include `443` as a separate entry in `TCP_PORTS` and keep a working TLS profile for that port in `NFQWS_ARGS`. For YouTube over QUIC, also check for `443` in `UDP_PORTS` and `--filter-udp=443` in `NFQWS_ARGS_QUIC`. Keep your other ports and strategies. Gnetwin itself does not require UDP.
- Keep the stock `zapret-lib.lua`, `zapret-antidpi.lua`, and `zapret-auto.lua` imports and `--blob` definitions in `NFQWS_BASE_ARGS`. If you removed them, restore the block from the configuration for your package version.
- To make the standard TCP and QUIC profiles read `user.list`, keep the stock `MODE_*` definitions and check the line below. For a manual list without automatic additions, use `$MODE_LIST` instead of `$MODE_AUTO`. In `$MODE_ALL`, you do not need to add domains for inclusion.

```sh
NFQWS_EXTRA_ARGS="$MODE_AUTO"
```

### 2. Check `/opt/etc/nfqws2/lists/user.list`

The [stock 1.6.2 list](https://github.com/nfqws/nfqws2-keenetic/blob/v1.6.2/etc/nfqws2/lists/user.list) already includes these entries. If you replaced it, add only missing lines, without `https://`, paths, or `*.`. The first three cover downloads and shared Google services. The rest cover YouTube, video streams, and images.

```text
gvt1.com
googleapis.com
googleusercontent.com
youtube.com
youtu.be
googlevideo.com
ytimg.com
ggpht.com
```

`googleapis.com` covers `play.googleapis.com` and `youtubei.googleapis.com` as well as many other APIs. If you deliberately keep a narrow list, you can specify these two names instead of the parent domain. Check `exclude.list` and `ipset_exclude.list` in the same directory without clearing them. These exclusions apply to the stock profiles and do not override Gnetwin’s separate IP profile.

**Do not add** Gnetwin networks to the general `ipset.list` or duplicate `--lua-init` or `--lua-desync=gnetwin` in `NFQWS_ARGS_CUSTOM`. The installer creates `lists/ipset_google.list`, installs the Lua file, and adds the profile. Editing `user.list` does not expand that IP list.

### 3. Apply changes only if you edited the settings

```sh
/opt/bin/sh -n /opt/etc/nfqws2/nfqws2.conf && /opt/etc/init.d/S51nfqws2 restart
```

Make sure the service starts, then run the installation command. Editing `nfqws2.conf` after installation will block automatic removal to protect your changes.

## Compatibility and limitations

The installer reads `iptables -t mangle -S nfqws_post` to detect the WAN interface, NFQUEUE number, and outgoing packet limit. It expects exactly one matching IPv4 TCP rule with port `443` listed explicitly, `--connbytes 1:N` in the original direction, a negated `0x40000000/0x40000000` mark match, and `--queue-bypass`.

The router also needs:

- The stock `S51nfqws2` startup script, the nfqws2 PID file, `zapret-lib`, and `zapret-antidpi`.
- `ipset` with `hash:net` support, `connskip`, PPE, and NFQUEUE.
- Entware cron configured to run jobs in `cron.1min`.

The `check` command does not insert firewall rules. Some missing kernel features may only become apparent during installation.

In `nfqws2.conf`, either omit `NFQWS_ARGS_CUSTOM` or use a single line in the form `NFQWS_ARGS_CUSTOM="..."`. Gnetwin puts its profile first and keeps existing arguments after `--new`. **For the selected subnets, the new profile may take precedence over existing profiles and their exclusions.**

The installer refuses to overwrite a legacy manual GnetKit or Gnet Guard installation. Review those files before removing anything. Compatibility with other Linux distributions, OpenWrt, multi-WAN setups, and third-party forks is not guaranteed.

## How it works

Gnetwin adjusts the advertised TCP receive window until it sees the TLS ClientHello, then compensates for the change in window scaling. The `GNET443` IP set covers three IPv4 networks:

- `172.217.0.0/16`
- `173.194.0.0/16`
- `74.125.0.0/16`

These networks cover only part of Google's infrastructure and include services other than Google Play. For TCP port 443, Gnetwin adds three rules to bypass PPE hardware acceleration and one NFQUEUE rule starting at packet `N+1`, where `N` is the existing packet limit. This may increase CPU usage. Gnetwin does not process IPv6 or UDP.

## Check status and traffic counters

```sh
/opt/bin/sh /opt/etc/gnetwin/install.sh status
iptables -t mangle -nvxL nfqws_post | grep GNET443
ipset list GNET443
```

Gnet Guard runs once a minute from `/opt/etc/cron.1min/gnetwin`. If the profile and queue settings still match, it restores missing rules and IP set entries. It does not start a stopped service or reinstall a deleted Lua file. Running `install` again checks the installation and restores rules; it does not upgrade the installed script.

## Uninstall and recover

To remove Gnetwin and restore the original configuration, run:

```sh
/opt/bin/sh /opt/etc/gnetwin/install.sh uninstall
```

The installer saves the original configuration in `/opt/etc/gnetwin/original`. If applying the changes fails, it attempts to roll them back. If a managed file has changed since installation, uninstall stops rather than overwriting your edits. Compare the current configuration with the backup and merge any changes you want to keep.

After removal, the backup remains in `/opt/etc/gnetwin.backup.*`. If the router loses power during installation, check the files and service status manually.

## Developer tests

Run the isolated test with a simulated firewall and service:

```sh
python3 tests/test.py
```

For a native dry run on x86_64 Linux, **use only a trusted IPK**. This test executes code from the package as root. It builds the command line using `_startup_args` and runs the actual `nfqws2 --dry-run` binary. It has been tested with IPK version 1.5.3.

```sh
sudo python3 tests/native.py /path/to/trusted-nfqws2-keenetic.ipk
```

Neither test verifies hardware PPE behavior. On the router, check that the NFQUEUE counter increases during a large direct TCP download from a covered subnet. Confirm that an app update finishes, then repeat both checks after restarting nfqws2.
