#!/usr/bin/env bash
# langlearn uninstaller. Removes the hook, the app, and the `lang` symlink.
# Your config and vocabulary are KEPT unless you pass --purge.

set -euo pipefail

HOME_DIR="${LANGLEARN_HOME:-$HOME/.langlearn}"
APP_DIR="$HOME_DIR/app"
SETTINGS="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
PURGE=false
[ "${1:-}" = "--purge" ] && PURGE=true

say() { printf '  %s\n' "$*"; }

echo "langlearn uninstaller"
echo

if [ -f "$SETTINGS" ] && command -v jq >/dev/null 2>&1; then
  cp "$SETTINGS" "$SETTINGS.bak-langlearn-uninstall"
  jq '
    if .hooks.UserPromptSubmit then
      .hooks.UserPromptSubmit |= (
        map(.hooks |= map(select(.command | test("langlearn-hook") | not)))
        | map(select((.hooks | length) > 0))
      )
      | if (.hooks.UserPromptSubmit | length) == 0 then del(.hooks.UserPromptSubmit) else . end
    else . end
  ' "$SETTINGS" > "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"
  say "removed hook from $SETTINGS"
fi

for d in ${LANGLEARN_BIN_DIR:-} "$HOME/.local/bin" /usr/local/bin; do
  if [ -L "$d/lang" ] && [ "$(readlink "$d/lang")" = "$APP_DIR/bin/lang" ]; then
    rm -f "$d/lang"; say "removed $d/lang"
  fi
done

rm -rf "$APP_DIR"
say "removed $APP_DIR"

if $PURGE; then
  rm -rf "$HOME_DIR"
  say "purged $HOME_DIR (config + vocabulary deleted)"
else
  say "kept your config + vocabulary in $HOME_DIR"
  say "  (delete them too with: $0 --purge)"
fi

echo
echo "Done. Restart Claude Code."
