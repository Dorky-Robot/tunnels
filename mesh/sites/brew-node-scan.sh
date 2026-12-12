#!/bin/zsh
# Does anything launchd runs on this box reach Homebrew's node? One line per job:
#   HIT  the plist names it, or a shell script it runs calls `node`/npm/npx or names Homebrew's node
#   ok   neither
# Scripts are those named in ProgramArguments, also inside `sh -c "…"` and `ssh localhost "sh ~/…"`.
# Then every running process whose image or libraries come from Homebrew's node.
setopt nullglob
uid=$(id -u)
# a script's lines with comments cut off; a NODE="${NODE:-…}" default counts only when the plist sets no NODE
calls_node() {
  sed -E 's/(^|[[:space:]])#.*$//' "$1" | grep -nE '(^|[[:space:];|&(`$"])(exec[[:space:]]+)?(node|npx|npm)([[:space:]]|$)|/opt/homebrew/(bin|opt|Cellar)/node' \
    | { if [ -n "$2" ]; then grep -vE '^[0-9]+:[[:space:]]*NODE="?\$\{NODE:-'; else cat; fi; }
}
hits=0
for p in ~/Library/LaunchAgents/*.plist /Library/LaunchAgents/*.plist /Library/LaunchDaemons/*.plist; do
  label=$(/usr/libexec/PlistBuddy -c 'Print :Label' "$p" 2>/dev/null)
  args=$(plutil -p "$p" 2>/dev/null | sed -n '/"ProgramArguments"/,/^  ]/p')
  wd=$(/usr/libexec/PlistBuddy -c 'Print :WorkingDirectory' "$p" 2>/dev/null)
  envnode=$(/usr/libexec/PlistBuddy -c 'Print :EnvironmentVariables:NODE' "$p" 2>/dev/null)
  [ -n "$envnode" ] && case "$envnode" in /opt/homebrew/*) envnode="";; esac
  [ -n "$label" ] || label="($(basename "$p"))"
  st=$(launchctl print gui/$uid/$label >/dev/null 2>&1 && echo loaded || echo unloaded)
  hit=""
  echo "$args" | grep -q '/opt/homebrew/\(bin\|opt\|Cellar\)/node' && hit="plist-names-brew-node"
  for f in $(echo "$args" | grep -oE '(~|/)[^" ;&|]+' | sed "s#^~#$HOME#"); do
    [ -f "$f" ] || continue
    case "$f" in *.js|*.mjs|*.cjs) continue;; esac
    case "$(file -b "$f")" in *text*|*script*) u=$(calls_node "$f" "$envnode"); [ -n "$u" ] && hit="$hit script:$f{$(echo "$u" | head -2 | tr '\n' ' ')}";; esac
  done
  [ -n "$hit" ] && hits=$((hits+1))
  printf '%-48s %-8s %s\n' "$label" "$st" "${hit:-ok}${envnode:+ (NODE=$envnode)}"
done
echo "jobs reaching Homebrew's node: $hits"
echo "running processes on Homebrew's node:"
lsof -n 2>/dev/null | awk '$9 ~ /\/opt\/homebrew\/Cellar\/node\// {print "  " $1, $2, $9}' | sort -u
echo "(end)"
