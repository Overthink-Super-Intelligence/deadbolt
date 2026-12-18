#!/bin/bash
# Runs Task mode's model over Tests/judge-cases.tsv and reports where it disagrees.
# Needs Apple Intelligence on. Usage: scripts/eval-judge.sh [cases.tsv]
# Tests/prompt-hard-cases.tsv holds tricky AI-chat prompts (disguised, injections, short replies…).
set -uo pipefail
cd "$(dirname "$0")/.."
CASES="${1:-Tests/judge-cases.tsv}"
swift build -q --product deadboltctl >/dev/null || exit 1
CTL="$(swift build --show-bin-path)/deadboltctl"

pass=0; fail=0; wrong_blocks=0
while IFS=$'\t' read -r expected task kind content _group; do
  [[ "$expected" == "expected" || -z "$expected" ]] && continue
  out="$("$CTL" judge "$task" "$kind" "$content" 2>&1)"
  got="${out%%:*}"
  if [[ "$got" == "$expected" ]]; then
    pass=$((pass+1)); echo "ok    $expected  $kind: $content"
  else
    fail=$((fail+1)); [[ "$got" == "BLOCK" ]] && wrong_blocks=$((wrong_blocks+1))
    echo "WRONG want $expected  $kind: $content  [task: $task]"
    echo "        got: $out"
  fi
done < "$CASES"
echo
echo "$pass right, $fail wrong ($wrong_blocks of them wrongly blocked)"
