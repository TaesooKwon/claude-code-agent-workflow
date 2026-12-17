#!/usr/bin/env bash
# doctor.sh [5e] destructive-cmd-ask 등록 점검 시험 — 가짜 킷(doctor.sh 사본)과 가짜 HOME(settings.json · 훅 파일)으로
# doctor 를 돌려 [5e] 구간만 본다. 실제 ~/.claude 는 읽지 않는다. 기대 문자열은 리터럴.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/doctor-5e.XXXXXX") || exit 1
trap 'case "$ROOT" in */doctor-5e.*) rm -rf "$ROOT" ;; esac' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
T=0; P=0; F=0
OUT="$ROOT/out"

# $1 = 케이스 이름, $2 = 등록 command 형태(plain = bash <경로> · obs = hook-obs 래퍼 꼴 · homevar = bash ${HOME}/…), $3 = onFailure(block|none|warn), $4 = 훅 파일(exec|noexec|none)
run5e() {
  local c="$ROOT/$1" k h cmd of
  k="$c/kit"; h="$c/home"
  mkdir -p "$k" "$h/.claude/hooks"
  cp "$HERE/doctor.sh" "$k/doctor.sh"
  case "$4" in
    exec|noexec) printf '#!/bin/bash\nexit 0\n' > "$h/.claude/hooks/destructive-cmd-ask.sh"
                 [ "$4" = exec ] && chmod 755 "$h/.claude/hooks/destructive-cmd-ask.sh" || chmod 644 "$h/.claude/hooks/destructive-cmd-ask.sh" ;;
  esac
  case "$2" in
    plain) cmd="bash $h/.claude/hooks/destructive-cmd-ask.sh" ;;
    homevar) cmd='bash ${HOME}/.claude/hooks/destructive-cmd-ask.sh' ;;
    obs)   cmd="W=\$HOME/.claude/hooks/hook-obs.sh; bash -n \"\$W\" 2>/dev/null && exec bash \"\$W\" $h/.claude/hooks/destructive-cmd-ask.sh || exec $h/.claude/hooks/destructive-cmd-ask.sh" ;;
  esac
  case "$3" in block) of='"block"' ;; warn) of='"warn"' ;; *) of=null ;; esac
  jq -n --arg c "$cmd" --argjson of "$of" \
    '{hooks:{PreToolUse:[{matcher:"Bash|mcp__.*-[Dd][Bb]__.*", hooks:[({type:"command",command:$c,timeout:10} + (if $of == null then {} else {onFailure:$of} end))]}]}}' \
    > "$h/.claude/settings.json"
  HOME="$h" SCRUB_NAMES_FILE="$c/none" PROJECTS_DIR="$c/none" bash "$k/doctor.sh" 2>&1 | sed -n '/=== \[5e\]/,/=== \[5f\]/p' | sed '1d;$d' > "$OUT"
}
has()  { T=$((T+1)); if grep -qF -- "$2" "$OUT"; then P=$((P+1)); else F=$((F+1)); printf 'FAIL %s (기대 [%s] 없음)\n' "$1" "$2"; sed 's/^/    | /' "$OUT"; fi; }
hasnt(){ T=$((T+1)); if grep -qF -- "$2" "$OUT"; then F=$((F+1)); printf 'FAIL %s ([%s] 있으면 안 됨)\n' "$1" "$2"; sed 's/^/    | /' "$OUT"; else P=$((P+1)); fi; }

run5e e1 plain none exec
has   "E1 onFailure 없음 = 경고" '⚠ destructive-cmd-ask 등록에 "onFailure": "block" 없음(1건)'
run5e e2 plain block exec
has   "E2 onFailure block = 통과" "✓ destructive-cmd-ask 등록이 실패 시 차단(onFailure=block)"
hasnt "E2 onFailure block = 경고 없음" '"onFailure": "block" 없음'
has   "E2 훅 파일 실재·실행 가능" "✓ destructive-cmd-ask 훅 파일 실재·실행 가능(~/.claude/hooks/destructive-cmd-ask.sh)"
run5e e3 plain warn exec
has   "E3 onFailure 가 block 아닌 값 = 경고" '⚠ destructive-cmd-ask 등록에 "onFailure": "block" 없음(1건)'
run5e e4 plain block none
has   "E4 훅 파일 없음 = 경고" "⚠ destructive-cmd-ask 등록이 가리키는 훅 파일 없음: ~/.claude/hooks/destructive-cmd-ask.sh"
run5e e5 plain block noexec
hasnt "E5 bash <경로> 꼴 + 실행 비트 없음 = 실행권한 경고 없음" "실행권한 없음"
has   "E5 bash <경로> 꼴 + 실행 비트 없음 = 실재 ok(실행 가능이라 쓰지 않음)" "✓ destructive-cmd-ask 훅 파일 실재(~/.claude/hooks/destructive-cmd-ask.sh — 등록이 bash·sh 로 실행해 실행 비트 불필요)"
run5e e7 obs block noexec
has   "E7 hook-obs 래퍼 꼴 + 실행 비트 없음 = 실행권한 경고" "⚠ destructive-cmd-ask 훅 파일 실행권한 없음(등록이 직접 실행한다): ~/.claude/hooks/destructive-cmd-ask.sh"
run5e e8 homevar block exec
hasnt "E8 \${HOME}/ 꼴 등록 = 파일 없음 경고 없음" "훅 파일 없음"
has   "E8 \${HOME}/ 꼴 등록 = 경로를 풀어 실재 확인" "✓ destructive-cmd-ask 훅 파일 실재·실행 가능(~/.claude/hooks/destructive-cmd-ask.sh)"
run5e e6 obs block exec
has   "E6 hook-obs 래퍼 꼴 등록에서도 경로를 뽑는다" "✓ destructive-cmd-ask 훅 파일 실재·실행 가능(~/.claude/hooks/destructive-cmd-ask.sh)"
hasnt "E6 래퍼 꼴 = 파일 없음 경고 없음" "훅 파일 없음"

echo "Tests run: $T, passed: $P, failed: $F"
[ "$T" -gt 0 ] && [ "$F" -eq 0 ]
