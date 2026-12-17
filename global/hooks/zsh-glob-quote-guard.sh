#!/usr/bin/env bash
# hook-policy: 강제=안내 · 도구부재=통과
# PreToolUse(Bash) 소프트 경고 — 인용 안 한 글롭 옵션값 감지(전역 규약 "grep 6판정 ⑤ 명령 실패와 결과 0 을 구분").
#   zsh 는 맞는 파일이 없는 글롭을 `no matches found` 로 실패시켜 그 명령을 실행하지 않는다 — 출력이 "0건"처럼 보여
#   부재 증명으로 오독된다(승격 대기열 3회째, 2026-09-03). `--include=*.java` 꼴은 낱말 전체가 글롭이고,
#   공백으로 뗀 꼴(`-name *.sql`)은 현재 디렉터리에 맞는 파일이 있으면 그 이름들로 전개된다.
#   대상 옵션 = grep --include/--exclude/--exclude-dir · rg -g/--glob · find -name/-iname/-path.
#   값이 따옴표로 시작하지 않고(백슬래시 이스케이프도 인용으로 본다) 공백 전에 * ? [ 가 있으면 경고.
#   차단하지 않는다(additionalContext) — 이 훅이 판정하는 값은 .tool_input.command 이고, 셸이 실제로 받는 문자열은 그와 다를 수 있다
#   (도구가 글롭을 이스케이프해 넘기면 같은 명령이 `no matches found` 로 실패하지 않는다). 그래서 이 값으로 실행 결과를 단정해 차단하지 않는다.
#   확인 = Bash 도구로 `grep -rl x --include=*.zz /tmp | head -1` 를 돌려 `no matches found` 가 나는지 본다(명령 꼴마다 결과가 다를 수 있다).
#   + 목록 변수 미분할(같은 명령에서 공백 든 값을 대입한 변수를 인용 없이 씀)도 같은 방식으로 경고한다.
# 안전: jq 부재·비대상 명령 → 조용히 exit 0(fail-open).
set -u

input=$(cat 2>/dev/null || true)
command -v jq >/dev/null 2>&1 || exit 0
cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null)
[ -n "$cmd" ] || exit 0

# heredoc 본문·주석은 셸이 글롭 확장하지 않으므로 검사에서 뺀다.
#   here-string(<<<word)은 히어독이 아니다 — 가린 사본으로 찾는다.
#   한계(경고형이라 미탐 = 경고 누락뿐): 인용 안의 `<<X`(echo "a <<X")도 히어독으로 읽어 뒤 줄 검사를 건너뛴다 ·
#   한 줄의 두 번째 히어독은 안 본다. (2026-09-18 S4)
body=$(printf '%s\n' "$cmd" | awk '
  BEGIN { skip = "" }
  skip != "" { line = $0; sub(/^[ \t]+/, "", line); if (line == skip) skip = ""; next }
  { l = $0; gsub(/<<</, "   ", l)
    if (match(l, /<<-?[ \t]*["'"'"']?[A-Za-z_][A-Za-z0-9_]*["'"'"']?/)) {
      d = substr(l, RSTART, RLENGTH); sub(/^<<-?[ \t]*/, "", d); gsub(/["'"'"']/, "", d); skip = d }
    sub(/[ \t]#.*$/, ""); print }')

hits=$(printf '%s' "$body" \
  | grep -oE "(^|[[:space:]])(--include|--exclude|--exclude-dir|--glob|-g|-name|-iname|-path|-wholename)(=|[[:space:]]+)[^'\"\\\\[:space:]]*[*?[][^[:space:]]*" \
  | sed -E 's/^[[:space:]]+//' | sort -u || true)

# 목록 변수 미분할: 같은 명령 안에서 인용된 공백 든 값으로 대입한 변수(V="a b")를 인용 없이($V·${V}) 쓰면 경고.
#   zsh 는 $V 를 단어로 나누지 않아 for x in $V · grep … $V 가 값 전체를 인자 1개로 받는다.
#   판정 = 대입이 같은 명령에 보이는 변수만(허용 목록식). 인용 제거는 근사 — 경고형이라 오탐·미탐 = 경고 문구뿐.
# ponytail: 대입이 명령 밖(이전 호출·환경)이거나 $(…) 값이면 못 본다 / 필요해지면 대입 형태를 넓힌다
splits=""
vars=$(printf '%s' "$body" \
  | grep -oE "(^|[[:space:];&|(])[A-Za-z_][A-Za-z0-9_]*=(\"[^\"]*[[:space:]][^\"]*\"|'[^']*[[:space:]][^']*')" \
  | sed -E 's/^[[:space:];&|(]+//; s/=.*$//' | sort -u || true)
if [ -n "$vars" ]; then
  unq=$(printf '%s' "$body" | sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g")
  for v in $vars; do
    printf '%s' "$unq" | grep -qE "\\\$($v([^A-Za-z0-9_]|\$)|\{$v\})" && splits="$splits \$$v"
  done
fi
[ -n "$hits" ] || [ -n "$splits" ] || exit 0

reason=""
if [ -n "$hits" ]; then
reason="[zsh 글롭 인용 경고] 인용 안 한 글롭 옵션값이 있습니다:
$(printf '%s\n' "$hits" | sed 's/^/  /')
zsh 는 맞는 파일이 없는 글롭을 'no matches found' 로 실패시켜 **그 명령을 실행하지 않습니다** — 출력이 0건처럼 보여 부재 증명으로 오독됩니다. \`--옵션=글롭\` 꼴은 낱말 전체가 글롭이라 도구가 이스케이프해 넘기는 경우가 아니면 실패하고, 공백으로 뗀 꼴은 실패하거나 현재 디렉터리의 파일 이름으로 전개됩니다.
⇒ 값을 인용하세요: --include='*.java' · -g '*.xml' · -name '*.sql'. (이 경고는 차단이 아닙니다.)"
fi
if [ -n "$splits" ]; then
  [ -z "$reason" ] || reason="$reason
"
  reason="${reason}[zsh 목록 변수 경고] 공백 든 값을 대입한 변수를 인용 없이 씁니다:${splits}
zsh 는 \$V 를 단어로 나누지 않습니다 — for x in \$V · grep … \$V 가 값 전체를 인자 1개로 받습니다.
⇒ 배열 A=(a b) + \"\${A[@]}\" 또는 \${=V}. (이 경고는 차단이 아닙니다.)"
fi

jq -n --arg r "$reason" '{hookSpecificOutput:{hookEventName:"PreToolUse",additionalContext:$r}}'
exit 0
