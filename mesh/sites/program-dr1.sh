#!/bin/bash
# Installs a service's own program on dorkyrobot1: a copy of Node's self-contained build from nodejs.org,
# at a path that does not change, signed with this box's certificate under the service's identifier.
# Does nothing when the pinned version is already there, signed so. Safe to run again, also over ssh.
#
#   bash program-dr1.sh <name> <identifier>      installs ~/.local/bin/<name>
#
# WHY (Felix, 11-10, d-172, "A service has its own name"; the log's how/service-names.md): the service
# ran as Homebrew's `node`, which died at start twice when Homebrew changed a library under it (simdjson,
# 11-10 and 12-11; the log's state/machines.md). Node's own build links only system libraries (checked
# below), so nothing Homebrew does can move or break it, and the process list names the service.
# The same Node dr1's Homebrew one was, so the program is the only change.
#
# Pinned: change NODE_VERSION and NODE_SHA256 together, from https://nodejs.org/dist/<v>/SHASUMS256.txt.
set -euo pipefail
NODE_VERSION=v26.12.1
NODE_SHA256=1901d539912c02afa10d1cc126943a8855a7eedebe830119463470db5e6c59e8
NAME=${1:?name, e.g. dogtopia}
IDENT=${2:?identifier, e.g. com.dogtopia.server}
DEST_DIR=${PROGRAM_DIR:-$HOME/.local/bin}
DEST=$DEST_DIR/$NAME
KC=$HOME/Library/Keychains/bahay-signing.keychain-db
PW=$HOME/services/bahay/secrets/signing-keychain-password
die() { echo "program-dr1: $*" >&2; exit 1; }

if [ -x "$DEST" ] && [ "$("$DEST" --version 2>/dev/null)" = "$NODE_VERSION" ] \
   && codesign -d -r- "$DEST" 2>&1 | grep -q "identifier \"$IDENT\" and certificate"; then
  echo "program: $DEST is $NODE_VERSION, signed as $IDENT"; exit 0
fi
[ -f "$KC" ] && [ -f "$PW" ] || die "no signing keychain at $KC: an ad hoc signature would be a new program at every install"
# this box's own certificate, whatever its name in brackets ("bahay desk (dr1)")
SIGN_ID=$(security find-identity -p codesigning "$KC" | sed -n 's/.*"\(bahay desk ([^)]*)\)".*/\1/p' | head -1)
[ -n "$SIGN_ID" ] || die "no 'bahay desk (…)' certificate in $KC"

work=$(mktemp -d "${TMPDIR:-/tmp}/$NAME-node.XXXXXX")
trap 'rm -rf "$work"' EXIT INT TERM HUP
tarball=node-$NODE_VERSION-darwin-arm64.tar.gz
curl -sfL --max-time 300 -o "$work/$tarball" "https://nodejs.org/dist/$NODE_VERSION/$tarball" || die "download failed"
echo "$NODE_SHA256  $work/$tarball" | shasum -a 256 -c - >/dev/null || die "$tarball does not match the pinned checksum"
tar -xzf "$work/$tarball" -C "$work" "node-$NODE_VERSION-darwin-arm64/bin/node"
new=$work/node-$NODE_VERSION-darwin-arm64/bin/node

# The whole point: nothing under /opt/homebrew (or any other package manager) may be linked.
if otool -L "$new" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/System/Library/|/usr/lib/)'; then
  die "the build links something outside the system (above)"
fi

# Hardened runtime with only what V8 needs to JIT. No native addons are loaded, so library validation stays.
cat > "$work/ent.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>com.apple.security.cs.allow-jit</key><true/>
  <key>com.apple.security.cs.allow-unsigned-executable-memory</key><true/>
</dict></plist>
PLIST
# the password goes to security on its stdin, never on a command line ps can read
printf 'unlock-keychain -p "%s" "%s"\n' "$(cat "$PW")" "$KC" | security -i >/dev/null
codesign -f --keychain "$KC" -s "$SIGN_ID" -i "$IDENT" -o runtime --entitlements "$work/ent.plist" "$new" 2>/dev/null
codesign -d -r- "$new" 2>&1 | grep -q "identifier \"$IDENT\" and certificate" || die "not signed by $SIGN_ID"
[ "$("$new" --version)" = "$NODE_VERSION" ] || die "the signed program does not start"
"$new" -e 'new WebAssembly.Module(new Uint8Array([0,97,115,109,1,0,0,0])); require("node:http"); require("node:sqlite")' \
  || die "the signed program cannot JIT or load its built-in modules"

# A new file renamed into place, never a copy over the running program (bahay, 11-05: OS_REASON_CODESIGNING).
mkdir -p "$DEST_DIR"
[ -f "$DEST" ] && cp -p "$DEST" "$DEST.prev"
cp "$new" "$DEST.new"
xattr -c "$DEST.new"
mv -f "$DEST.new" "$DEST"
echo "program: installed $DEST, $NODE_VERSION from nodejs.org, signed by $SIGN_ID as $IDENT"
