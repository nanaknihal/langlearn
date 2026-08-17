#!/usr/bin/env bash
# langlearn installer (non-plugin path).
#
#   git clone https://github.com/<you>/langlearn.git && cd langlearn && ./install.sh
#
# Installs the app to ~/.langlearn/app, puts `lang` on your PATH, and registers
# the UserPromptSubmit hook in ~/.claude/settings.json. Idempotent; backs up
# settings.json before touching it. Undo with ./uninstall.sh.

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOME_DIR="${LANGLEARN_HOME:-$HOME/.langlearn}"
APP_DIR="$HOME_DIR/app"
SETTINGS="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
REPO="https://github.com/nanaknihal/langlearn.git"

say()  { printf '  %s\n' "$*"; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

echo "langlearn installer"
echo

# ── dependencies ────────────────────────────────────────────────────────────
missing=""
for c in jq shuf awk bash; do
  command -v "$c" >/dev/null 2>&1 || missing="$missing $c"
done
if [ -n "$missing" ]; then
  echo "Missing required commands:$missing"
  echo "  macOS:  brew install jq coreutils"
  echo "  Debian: sudo apt install jq coreutils"
  die "install the above, then re-run"
fi
say "dependencies ok (jq, shuf, awk, bash)"

# ── app files ───────────────────────────────────────────────────────────────
mkdir -p "$HOME_DIR"
if [ -f "$SELF_DIR/bin/lang" ]; then
  SRC="$SELF_DIR"
else
  command -v git >/dev/null 2>&1 || die "run this from a clone of the repo, or install git"
  say "fetching source..."
  rm -rf "$APP_DIR.tmp"
  git clone --depth 1 "$REPO" "$APP_DIR.tmp" >/dev/null 2>&1 || die "clone failed: $REPO"
  SRC="$APP_DIR.tmp"
fi

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR"
cp -R "$SRC/bin" "$SRC/hooks" "$SRC/config.default.json" "$APP_DIR/"
rm -rf "$APP_DIR.tmp"
chmod +x "$APP_DIR/bin/lang" "$APP_DIR/hooks/langlearn-hook.sh"
say "app installed to $APP_DIR"

# ── user data (never overwritten) ───────────────────────────────────────────
if [ -f "$HOME_DIR/config.json" ]; then
  say "kept your existing config.json"
else
  cp "$APP_DIR/config.default.json" "$HOME_DIR/config.json"
  say "created $HOME_DIR/config.json"
fi
[ -f "$HOME_DIR/vocab.tsv" ] || : > "$HOME_DIR/vocab.tsv"

# ── PATH ────────────────────────────────────────────────────────────────────
BIN_DIR="${LANGLEARN_BIN_DIR:-}"
if [ -z "$BIN_DIR" ]; then
  for d in "$HOME/.local/bin" /usr/local/bin; do
    if [ -d "$d" ] && [ -w "$d" ]; then BIN_DIR="$d"; break; fi
  done
fi
if [ -z "$BIN_DIR" ]; then
  BIN_DIR="$HOME/.local/bin"
fi
mkdir -p "$BIN_DIR"
if [ -e "$BIN_DIR/lang" ] && [ ! -L "$BIN_DIR/lang" ]; then
  die "$BIN_DIR/lang already exists and is not a symlink — move it aside first"
fi
ln -sf "$APP_DIR/bin/lang" "$BIN_DIR/lang"
say "linked $BIN_DIR/lang"
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) say "NOTE: $BIN_DIR is not on your PATH — add it to your shell rc" ;;
esac

# ── Claude Code hook ────────────────────────────────────────────────────────
HOOK_CMD="bash \"$APP_DIR/hooks/langlearn-hook.sh\""
mkdir -p "$(dirname "$SETTINGS")"
[ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"

if jq -e --arg c "$HOOK_CMD" '
  [(.hooks.UserPromptSubmit // [])[].hooks[]?.command] | index($c)' "$SETTINGS" >/dev/null 2>&1; then
  say "hook already registered in $SETTINGS"
else
  cp "$SETTINGS" "$SETTINGS.bak-langlearn"
  # Drop any stale langlearn entry, then append the current one.
  jq --arg c "$HOOK_CMD" '
    .hooks //= {}
    | .hooks.UserPromptSubmit //= []
    | .hooks.UserPromptSubmit |= (
        map(.hooks |= map(select(.command | test("langlearn-hook") | not)))
        | map(select((.hooks | length) > 0))
      )
    | .hooks.UserPromptSubmit += [{hooks: [{type: "command", command: $c, timeout: 5}]}]
  ' "$SETTINGS" > "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"
  say "registered hook in $SETTINGS (backup: $SETTINGS.bak-langlearn)"
fi

echo
echo "Done. Restart Claude Code, then:"
echo
echo "    lang                    # see current settings"
echo "    lang set fr 20          # 20% of prompts get French"
echo "    lang add es Spanish     # teach it a new language"
echo "    lang off                # kill switch"
echo
echo "Uninstall: $SELF_DIR/uninstall.sh"
