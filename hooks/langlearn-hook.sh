#!/usr/bin/env bash
# langlearn — UserPromptSubmit hook.
#
# Probabilistically asks Claude to weave a language you're learning into its
# next response. Every language is defined in config.json; nothing is hardcoded.
# Exits 0 with no output = a completely normal English-only turn.
#
# Data lives in $LANGLEARN_HOME (default ~/.langlearn), never next to this script,
# so plugin updates never clobber your config or vocabulary.

set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOME_DIR="${LANGLEARN_HOME:-$HOME/.langlearn}"
CFG="$HOME_DIR/config.json"
STATE="$HOME_DIR/.state.json"
VOCAB="$HOME_DIR/vocab.tsv"

command -v jq >/dev/null 2>&1 || exit 0

# First run: seed the data dir from the shipped defaults.
if [ ! -f "$CFG" ]; then
  mkdir -p "$HOME_DIR" 2>/dev/null || exit 0
  cp "$SELF_DIR/../config.default.json" "$CFG" 2>/dev/null || exit 0
fi
[ -f "$VOCAB" ] || : > "$VOCAB"

input=$(cat)
prompt=$(printf '%s' "$input" | jq -r '.prompt // empty' 2>/dev/null) || exit 0

[ "$(jq -r '.enabled // false' "$CFG" 2>/dev/null)" = "true" ] || exit 0

# Skip slash commands, bash passthroughs, and trivial prompts — no lesson on "/model" or "ok".
case "$prompt" in "/"*|"!"*) exit 0 ;; esac
[ "${#prompt}" -ge 15 ] || exit 0

intensity=$(jq -r '.intensity // "light"' "$CFG")
cooldown_min=$(jq -r '.cooldown_minutes // 10' "$CFG")
max_day=$(jq -r '.max_per_day // 12' "$CFG")
show_notice=$(jq -r '.show_notice // true' "$CFG")

now=$(date +%s)
today=$(date +%F)
last=0 count=0 day="$today"
if [ -f "$STATE" ]; then
  last=$(jq -r '.last // 0' "$STATE" 2>/dev/null || echo 0)
  day=$(jq -r '.day // ""' "$STATE" 2>/dev/null || echo "")
  count=$(jq -r '.count // 0' "$STATE" 2>/dev/null || echo 0)
fi
[ "$day" = "$today" ] || count=0

# Anti-overwhelm gates: a cooldown between triggered turns, and a daily cap.
[ $(( now - last )) -ge $(( cooldown_min * 60 )) ] || exit 0
[ "$count" -lt "$max_day" ] || exit 0

# Weighted pick across every configured language. Percentages are absolute
# (french 15 + spanish 10 = 25% of prompts trigger); the remainder stays English.
roll=$(( RANDOM % 100 ))
lang=$(jq -r --argjson roll "$roll" '
  [.languages // {} | to_entries[] | select((.value.percent // 0) > 0)]
  | reduce .[] as $e ({acc: 0, pick: ""};
      if .pick == "" and $roll < (.acc + ($e.value.percent // 0))
      then {acc: (.acc + ($e.value.percent // 0)), pick: $e.key}
      else {acc: (.acc + ($e.value.percent // 0)), pick: .pick}
      end)
  | .pick' "$CFG" 2>/dev/null)
[ -n "$lang" ] && [ "$lang" != "null" ] || exit 0

jq -n --argjson last "$now" --arg day "$today" --argjson count $(( count + 1 )) \
  '{last: $last, day: $day, count: $count}' > "$STATE.tmp" 2>/dev/null \
  && mv "$STATE.tmp" "$STATE"

lname=$(jq -r --arg l "$lang" '.languages[$l].name // (($l[0:1] | ascii_upcase) + $l[1:])' "$CFG")
level=$(jq -r --arg l "$lang" '.languages[$l].level // "beginner"' "$CFG")
code=$(jq -r --arg l "$lang" '.languages[$l].aliases[0] // $l' "$CFG")
native_script=$(jq -r --arg l "$lang" '.languages[$l].native_script // ""' "$CFG")
script_mode=$(jq -r --arg l "$lang" '.languages[$l].script // "both"' "$CFG")
example=$(jq -r --arg l "$lang" '.languages[$l].example // ""' "$CFG")

# Spaced repetition: 2 random previously-logged words for this language.
review=$(awk -F'\t' -v l="$lang" '$2 == l {print "- " $3 " (" $4 " — " $5 ")"}' "$VOCAB" 2>/dev/null | shuf -n 2 2>/dev/null || true)

# How to render the language depends on whether it uses a non-Latin script.
if [ -n "$native_script" ]; then
  eg=""
  [ -n "$example" ] && eg=", e.g. $example"
  case "$script_mode" in
    latin)
      format_rule="Write $lname in Latin transliteration ONLY — the user's terminal cannot render $native_script. Follow each phrase with (English meaning) on first use. Do not use $native_script script." ;;
    native)
      format_rule="Write $lname in $native_script script, followed by (English meaning) on first use; transliteration optional." ;;
    *)
      format_rule="Write $lname in $native_script script, immediately followed by (transliteration — English meaning) on first use${eg}." ;;
  esac
else
  format_rule="Give each $lname phrase inline, immediately followed by the English in parentheses on first use."
fi

case "$level" in
  intermediate)
    level_rule="Learner level: INTERMEDIATE (B1-B2). Use complete natural sentences with varied tenses and connectors. Gloss full sentences, but individual words only if not everyday vocabulary." ;;
  advanced)
    level_rule="Learner level: ADVANCED (C1). Use natural, idiomatic phrasing as a native speaker would, including colloquialisms. Gloss only genuinely uncommon words or idioms — skip translations of anything an advanced learner should know."
    [ -n "$native_script" ] && level_rule+=" Transliteration optional; $native_script alone is fine for familiar words." ;;
  *)
    level_rule="Learner level: BEGINNER (A1-A2). Use only high-frequency everyday words and short simple phrases (present tense preferred). Always gloss everything on first use. Prefer re-using words from the review list over introducing new ones." ;;
esac

case "$intensity" in
  medium)
    dose="Write ONE complete sentence of the response in $lname (a good spot: the opening status line or the final summary sentence), plus 1-2 extra $lname words woven into the English prose."
    maxnew=3 ;;
  deep)
    dose="Make roughly ONE-THIRD of the response $lname: write the opening line and the final summary in $lname, and alternate several key sentences through the body ($lname first, with its English gloss right after). Every critical technical fact must still appear in English."
    maxnew=5 ;;
  *)
    dose="Weave in just 1-2 short $lname words or phrases at natural points in the response. Keep it light — a seasoning, not a lesson."
    maxnew=2 ;;
esac

ctx="LANGUAGE-LEARNING TURN (a standing request from the user, who is learning $lname; tuned via the \`lang\` CLI — this fires only occasionally by design).

For THIS response only: $dose
$format_rule
$level_rule
Rules: the technical content must remain fully understandable from the English alone — never let $lname obscure an answer, a command, or a warning. Do not add a separate language lesson section; integrate naturally. Code, identifiers, and commands stay in English.
SCOPE — chat dialog ONLY: $lname goes solely into your conversational replies to the user. Anything with an audience beyond this chat stays 100% English: file contents, code comments, commit messages, PR titles/bodies, GitHub issues/comments, docs, emails, Slack/social/public posts, published artifacts, and any tool-call payloads. If a response is mostly such outward-facing content, skip the $lname entirely for that turn.
"
if [ -n "$review" ]; then
  ctx+="
Spaced repetition — if any fits naturally, reuse one of these previously-learned words:
$review
"
fi
ctx+="
End the response with a one-line footer: 📚 followed by each NEW $lname word you used (max $maxnew) as: word (translit — meaning). Then log each new word by running: lang vocab-add $code \"<word>\" \"<translit or ->\" \"<meaning>\" (this command is pre-approved; run it silently, one call per word, skip words already in the review list)."

notice_json='{}'
if [ "$show_notice" = "true" ]; then
  notice_json=$(jq -n --arg m "🌍 langlearn: $lname sprinkle this turn ($intensity, $level) — tune with \`lang\`, disable with \`lang off\`" '{systemMessage: $m}')
fi

jq -n --arg ctx "$ctx" --argjson extra "$notice_json" \
  '{hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: $ctx}, suppressOutput: true} + $extra'
exit 0
