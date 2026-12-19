# FireHOL web firewall

This optional filter requires systemd, iptables, ipset, and a web listener on
the host that sees the original client IP. Inspect the active firewall and
confirm that inbound HTTP and HTTPS traverse the host's IPv4 `INPUT` chain
before installation. Keep any manual Nginx denies in place during verification.

The boot service inserts one jump in IPv4 `INPUT`. It checks the source of
original-direction inbound TCP traffic for ports 80 and 443, excluding loopback.
Listed packets are dropped before reaching Nginx. SSH, monitoring on other
ports, outbound connections and Docker forwarding keep their existing rules.
The published feed contains IPv4 only. Recheck the traffic path before using
this policy on a server with a CDN, reverse proxy or Docker-published web ports.

## Install

Run these commands as root on the confirmed host from a staged copy of this
checkout. Install the FireHOL tools with recommendations disabled so apt
leaves the FireHOL firewall package out of the transaction. The package ships
`update-ipsets`, which downloads only the published
[`firehol_webserver` aggregate](https://github.com/firehol/blocklist-ipsets/blob/master/firehol_webserver.netset)
into a private workspace.

```sh
apt-get install --no-install-recommends firehol-tools ipset
install -d -m 0755 /etc/historyforge-firehol/ipsets.d /usr/local/libexec
install -m 0644 config/firehol/update-ipsets.conf /etc/historyforge-firehol/
install -m 0644 config/firehol/ipsets.d/webserver.conf /etc/historyforge-firehol/ipsets.d/
touch /etc/historyforge-firehol/allowlist
chmod 0644 /etc/historyforge-firehol/allowlist
install -m 0755 script/historyforge-firehol /usr/local/libexec/historyforge-firehol
install -m 0644 config/firehol/*.service config/firehol/*.timer /etc/systemd/system/
systemctl daemon-reload
systemctl start historyforge-firehol-update.service
systemctl enable --now historyforge-firehol.service
systemctl enable --now historyforge-firehol-update.timer
```

Check that the first refresh exits successfully before starting the boot service.
The timer fetches every six hours with jitter and catches up after downtime.
The helper validates the feed header, IPv4 CIDRs, declared unique address count
and size limits. It rejects empty feeds and any resulting prefix broader than
`/16`. The published ranges are used as supplied, with equivalent adjacent
ranges condensed and local exceptions subtracted. A failed download, validation
or kernel set load leaves the previous live set and boot snapshot in place.
Refreshes swap one set atomically and preserve the firewall counters. The boot
service restores the local snapshot before Nginx starts, without a download.

## Check the filter

```sh
systemctl list-timers historyforge-firehol-update.timer
journalctl -u historyforge-firehol-update.service -n 30 --no-pager
jq '{refreshed_at, source_networks: (.source | length), effective_networks: (.effective | length)}' /var/lib/historyforge-firehol/last-good.json
ipset list historyforge_web -terse
iptables -nvxL HF_FIREHOL_WEB
ipset test historyforge_web "$IP_TO_CHECK"
```

Set `IP_TO_CHECK` to the IPv4 address you want to check. A successful
`ipset test` matches the effective set after allowlisting. For a listed
source, compare the drop counters before and after traffic arrives. From a
regular external client, check port 80 redirects to HTTPS and that HTTPS
`/check.txt` responds for each site on the host. Open a fresh SSH session and
check the health of any monitoring and application services.

The saved timestamp reports the last successful fetch and application, even
when the feed was unchanged. To check when FireHOL published the data, read
the `This File Date` header in its
[published feed](https://raw.githubusercontent.com/firehol/blocklist-ipsets/master/firehol_webserver.netset).
If the local refresh timestamp goes stale, inspect the update journal for
network, format or kernel errors and run
`systemctl start historyforge-firehol-update.service` to retry. If another
firewall manager changes the rules, verify the INPUT jump and run
`systemctl restart historyforge-firehol.service` to restore it from disk.
Treat changes to the iptables backend or public web path as a reason to
recheck the hook.

For temporary diagnostics, set `HF_FIREHOL_LOG=1` in
`/etc/default/historyforge-firehol` and restart `historyforge-firehol.service`.
Use `journalctl -k --grep='hf-firehol:'`. The global limit is six packets
per minute with an initial burst of ten, while counters track every drop.
Remove the setting and restart the service to turn packet logging off.
Restarting the restore service resets its chain counters.

## Allowlist

Add one IPv4 address or CIDR per line to `/etc/historyforge-firehol/allowlist`.
Blank lines and `#` comments are accepted. Apply immediately against the
last successful feed with `systemctl reload historyforge-firehol.service`.
An invalid entry leaves the previous policy in place. Check the address with
`ipset test` after the reload. An exception applies to the FireHOL rule.
Nginx and other firewall rules still apply.

## Remove

Use root on the affected host. Disable both units before removing live
rules so neither scheduled updates nor reboots restore the policy.

```sh
systemctl disable --now historyforge-firehol-update.timer historyforge-firehol.service
systemctl stop historyforge-firehol-update.service
iptables -w 10 -D INPUT ! -i lo -p tcp -m multiport --dports 80,443 -m conntrack --ctdir ORIGINAL -j HF_FIREHOL_WEB
iptables -w 10 -F HF_FIREHOL_WEB
iptables -w 10 -X HF_FIREHOL_WEB
ipset destroy historyforge_web
ipset destroy historyforge_web_next
rm -f /etc/systemd/system/historyforge-firehol.service \
  /etc/systemd/system/historyforge-firehol-update.service \
  /etc/systemd/system/historyforge-firehol-update.timer \
  /usr/local/libexec/historyforge-firehol /etc/default/historyforge-firehol \
  /var/lib/systemd/timers/stamp-historyforge-firehol-update.timer
rm -r /etc/historyforge-firehol /var/lib/historyforge-firehol
systemctl daemon-reload
```

Skip a rule or set deletion if it is already absent. Export the allowlist or
snapshot first if you want to retain it. The `firehol-tools` and `ipset`
packages can be removed if no other host tooling uses them.
