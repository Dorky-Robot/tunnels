#!/bin/bash
# Sara's site, sarameig.gs, on dorkyrobot1: its own program and its two jobs. Run ON dr1; safe to run again.
#
#   bash sarameiggs-dr1.sh          install ~/.local/bin/sarameiggs, write refresh.sh and both plists,
#                                   reload a job only if its plist changed
#   bash sarameiggs-dr1.sh --diff   show what it would change, change nothing
#
#   com.dorkyrobot.sarameiggs-site      ~/Projects/humOS/sarameig.gs/serve.js on 127.0.0.1:3460
#   com.dorkyrobot.sarameiggs-refresh   06:15 nightly: refresh.sh rebuilds public/ from site/ (her latest
#                                       videos from YouTube's public feed) and kickstarts the site
#
# The site moved here from dr2 on 11-10 (the log's state/where-things-run.md) and its jobs were written
# by hand then; this is their source until bahay's deploy delivers the site (ticket
# bahay/deploy-sarameigs-site-to-dr1). Both ran Homebrew's node, which died at start twice when Homebrew
# changed a library under it (11-10, 12-11); now they run sarameiggs, nodejs.org's build under the site's
# name (program-dr1.sh beside this; the log's how/service-names.md). Loopback only: no firewall entry.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "sarameiggs-dr1: $*" >&2; exit 1; }
[ "$(scutil --get LocalHostName 2>/dev/null)" = dorkyrobot1 ] || [ -n "${SITE_ANY_HOST:-}" ] || die "this installs on dorkyrobot1"
home=$HOME/Projects/humOS/sarameig.gs
prog=$HOME/.local/bin/sarameiggs
la=$HOME/Library/LaunchAgents
[ -f "$home/serve.js" ] && [ -d "$home/site" ] || die "no $home/serve.js or $home/site"

dry=no; [ "${1:-}" = --diff ] && { dry=yes; la=$(mktemp -d); cp -p "$HOME/Library/LaunchAgents"/com.dorkyrobot.sarameiggs-*.plist "$la/"; }
if [ $dry = no ]; then bash "$here/program-dr1.sh" sarameiggs com.dorkyrobot.sarameiggs-site; [ -x "$prog" ] || die "no $prog"; fi

cat > "$home/refresh.sh.new" <<SH
#!/bin/sh
# Nightly: rebuild Sara's page (new videos from YouTube's public feed), swap it in, and restart
# the server so it reads the new csp.txt. A failed build leaves the page as it was.
# Written by the tunnels repo's mesh/sites/sarameiggs-dr1.sh; change it there.
set -eu
here=\$(cd "\$(dirname "\$0")" && pwd)
cd "\$here/site"
rm -rf public
$prog build.js
rm -rf "\$here/public.new"; cp -R public "\$here/public.new"
rm -rf "\$here/public.old"; mv "\$here/public" "\$here/public.old"; mv "\$here/public.new" "\$here/public"; rm -rf "\$here/public.old"
launchctl kickstart -k gui/\$(id -u)/com.dorkyrobot.sarameiggs-site
sleep 1; curl -fsS -o /dev/null -w "serving: HTTP %{http_code} in %{time_total}s\n" http://127.0.0.1:3460/
SH
sh -n "$home/refresh.sh.new"
if [ $dry = yes ]; then diff "$home/refresh.sh" "$home/refresh.sh.new" || true; rm -f "$home/refresh.sh.new"
else mv -f "$home/refresh.sh.new" "$home/refresh.sh"; fi

plist() { # label body: writes $la/<label>.plist.new
  { echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
    echo '<plist version="1.0"><dict>'
    echo "  <key>Label</key><string>$1</string>"
    printf '%s\n' "$2"
    echo '</dict></plist>'; } > "$la/$1.plist.new"
  plutil -lint "$la/$1.plist.new" >/dev/null
}
plist com.dorkyrobot.sarameiggs-site "  <key>ProgramArguments</key><array><string>$prog</string><string>$home/serve.js</string><string>3460</string><string>$home/public</string></array>
  <key>WorkingDirectory</key><string>$home</string>
  <key>RunAtLoad</key><true/><key>KeepAlive</key><true/><key>ThrottleInterval</key><integer>10</integer>
  <key>StandardOutPath</key><string>$home/logs/site.log</string><key>StandardErrorPath</key><string>$home/logs/site.log</string>"
plist com.dorkyrobot.sarameiggs-refresh "  <key>ProgramArguments</key><array><string>/bin/sh</string><string>$home/refresh.sh</string></array>
  <key>WorkingDirectory</key><string>$home</string>
  <key>StartCalendarInterval</key><dict><key>Hour</key><integer>6</integer><key>Minute</key><integer>15</integer></dict>
  <key>StandardOutPath</key><string>$home/logs/refresh.log</string><key>StandardErrorPath</key><string>$home/logs/refresh.log</string>"

# A changed plist needs a reload (kickstart reruns the loaded definition). Both halves detached, so a
# dropped ssh cannot leave a job unloaded (the log's how/remote-access.md); the old plist is kept in
# retired/ so going back is one copy and one reload.
if [ $dry = yes ]; then
  for label in com.dorkyrobot.sarameiggs-site com.dorkyrobot.sarameiggs-refresh; do
    echo "== $label"; diff "$la/$label.plist" "$la/$label.plist.new" && echo "(unchanged)" || true
  done
  rm -rf "$la"; exit 0
fi
for label in com.dorkyrobot.sarameiggs-site com.dorkyrobot.sarameiggs-refresh; do
  p=$la/$label.plist
  if [ -f "$p" ] && cmp -s "$p.new" "$p"; then rm "$p.new"; echo "$label: unchanged"; continue; fi
  mkdir -p "$la/retired"; [ -f "$p" ] && cp -p "$p" "$la/retired/$label.plist.before-$(date +%Y%m%d%H%M)"
  mv -f "$p.new" "$p"
  if launchctl print "gui/$UID/$label" >/dev/null 2>&1; then
    nohup sh -c "launchctl bootout gui/$UID/$label; sleep 2; launchctl bootstrap gui/$UID $p" >/dev/null 2>&1 &
  else launchctl bootstrap "gui/$UID" "$p"; fi
  echo "$label: written and reloaded"
done
sleep 4
for _ in $(seq 40); do
  pid=$(launchctl print "gui/$UID/com.dorkyrobot.sarameiggs-site" 2>/dev/null | sed -n 's/^[[:space:]]*pid = //p')
  if [ -n "$pid" ] && curl -s -o /dev/null -m 2 http://127.0.0.1:3460/; then
    echo "sarameig.gs answers on 127.0.0.1:3460 (pid $pid, $(ps -o comm= -p "$pid"))"
    launchctl print "gui/$UID/com.dorkyrobot.sarameiggs-refresh" >/dev/null 2>&1 && echo "refresh: loaded" || die "refresh not loaded"
    exit 0
  fi
  sleep 0.5
done
die "sarameig.gs did not answer on 127.0.0.1:3460 in 20 s; see $home/logs/site.log"
