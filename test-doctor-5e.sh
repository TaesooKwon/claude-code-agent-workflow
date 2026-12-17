#!/usr/bin/env bash
# doctor.sh [5e] 실패 시 차단 훅 등록(킷 템플릿 onFailure=block) 점검 시험 — 가짜 킷(doctor.sh 사본 · 가짜 템플릿)과 가짜 HOME(settings.json · 훅 파일)으로
# doctor 를 돌려 [5e] 구간(과 [5e] 가 판정한 훅 파일을 다시 보지 않는지 [5h] 구간)만 본다. 실제 ~/.claude 는 읽지 않는다. 기대 문자열은 리터럴.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/doctor-5e.XXXXXX") || exit 1
trap 'case "$ROOT" in */doctor-5e.*) rm -rf "$ROOT" ;; esac' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
T=0; P=0; F=0
OUT="$ROOT/out"; OUTH="$ROOT/outh"
# 가짜 템플릿 — TPL1 = destructive-cmd-ask 의 실패 시 차단 등록 하나(E 케이스) · TPL3 = 실패 시 차단 등록 셋 + 차단 아닌 등록 하나(G 케이스)
TPL1='{"hooks":{"PreToolUse":[{"matcher":"Bash|mcp__.*-[Dd][Bb]__.*","hooks":[{"type":"command","command":"bash __HOME__/.claude/hooks/destructive-cmd-ask.sh","onFailure":"block"}]}]}}'
TPL3='{"hooks":{"PreToolUse":[
 {"matcher":"Bash|mcp__.*-[Dd][Bb]__.*","hooks":[{"type":"command","command":"bash __HOME__/.claude/hooks/destructive-cmd-ask.sh","onFailure":"block"}]},
 {"matcher":"Bash","hooks":[{"type":"command","command":"__HOME__/.claude/hooks/mvn-am-guard.sh"},{"type":"command","command":"__HOME__/.claude/hooks/git-push-guard.sh","onFailure":"block"}]},
 {"matcher":"Write","hooks":[{"type":"command","command":"__HOME__/.claude/hooks/write-overwrite-guard.sh","onFailure":"block"}]}]}}'

# $1 = 케이스 이름, $2 = 등록 command 형태(plain = bash <경로> · obs = hook-obs 래퍼 꼴 · homevar = bash ${HOME}/… · unreg = 등록 없음), $3 = onFailure(block|none|warn), $4 = 훅 파일(exec|noexec|none)
run5e() {
  local c="$ROOT/$1" k h cmd of
  k="$c/kit"; h="$c/home"
  mkdir -p "$k/global" "$h/.claude/hooks"
  cp "$HERE/doctor.sh" "$k/doctor.sh"; printf '%s\n' "$TPL1" > "$k/global/settings.json.template"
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
  if [ "$2" = unreg ]; then printf '{"hooks":{"PreToolUse":[]}}\n' > "$h/.claude/settings.json"
  else
  jq -n --arg c "$cmd" --argjson of "$of" \
    '{hooks:{PreToolUse:[{matcher:"Bash|mcp__.*-[Dd][Bb]__.*", hooks:[({type:"command",command:$c,timeout:10} + (if $of == null then {} else {onFailure:$of} end))]}]}}' \
    > "$h/.claude/settings.json"
  fi
  HOME="$h" SCRUB_NAMES_FILE="$c/none" PROJECTS_DIR="$c/none" bash "$k/doctor.sh" 2>&1 | sed -n '/=== \[5e\]/,/=== \[5f\]/p' | sed '1d;$d' > "$OUT"
}
has()  { T=$((T+1)); if grep -qF -- "$2" "$OUT"; then P=$((P+1)); else F=$((F+1)); printf 'FAIL %s (기대 [%s] 없음)\n' "$1" "$2"; sed 's/^/    | /' "$OUT"; fi; }
hasnt(){ T=$((T+1)); if grep -qF -- "$2" "$OUT"; then F=$((F+1)); printf 'FAIL %s ([%s] 있으면 안 됨)\n' "$1" "$2"; sed 's/^/    | /' "$OUT"; else P=$((P+1)); fi; }
hasnt_h(){ T=$((T+1)); if grep -qF -- "$2" "$OUTH"; then F=$((F+1)); printf 'FAIL %s ([5h] 에 [%s] 있으면 안 됨)\n' "$1" "$2"; sed 's/^/    | /' "$OUTH"; else P=$((P+1)); fi; }
# G·R 케이스 — mkc = 케이스 폴더(C·K·H · $2 = 템플릿 내용, - 면 파일 없음) · hk = 가짜 훅 파일($2 = 권한) · go = doctor 실행($OUT = [5e] 구간, $OUTH = [5h] 구간)
mkc() { C="$ROOT/$1"; K="$C/kit"; H="$C/home"; mkdir -p "$K/global" "$H/.claude/hooks"; cp "$HERE/doctor.sh" "$K/doctor.sh"; [ "$2" = - ] || printf '%s\n' "$2" > "$K/global/settings.json.template"; }
hk() { printf '#!/bin/bash\nexit 0\n' > "$H/.claude/hooks/$1"; chmod "${2:-755}" "$H/.claude/hooks/$1"; }
go() {
  HOME="$H" SCRUB_NAMES_FILE="$C/none" PROJECTS_DIR="$C/none" bash "$K/doctor.sh" > "$C/all" 2>&1
  sed -n '/=== \[5e\]/,/=== \[5f\]/p' "$C/all" | sed '1d;$d' > "$OUT"
  sed -n '/=== \[5h\]/,/=== \[5i\]/p' "$C/all" | sed '1d;$d' > "$OUTH"
}
# 라이브 settings.json — $1 = jq -n 식(아래 DCA = 정합한 destructive-cmd-ask 그룹 · $D 로 넘긴다)
live() { jq -n --argjson D "$DCA" "$1" > "$H/.claude/settings.json"; }
DCA='{"matcher":"Bash|mcp__.*-[Dd][Bb]__.*","hooks":[{"type":"command","command":"bash ~/.claude/hooks/destructive-cmd-ask.sh","onFailure":"block"}]}'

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
has   "E4 훅 파일 없음 = 조치 문구" "~/.claude/hooks/destructive-cmd-ask.sh — 등록의 경로가 맞으면 킷 global/hooks/destructive-cmd-ask.sh 를 머신 토큰을 치환해(bootstrap-machine.sh 의 subst) 그 자리에 설치하고, 경로가 틀렸으면 등록의 command 를 고친다"
run5e e5 plain block noexec
hasnt "E5 bash <경로> 꼴 + 실행 비트 없음 = 실행권한 경고 없음" "실행권한 없음"
has   "E5 bash <경로> 꼴 + 실행 비트 없음 = 실재 ok(실행 가능이라 쓰지 않음)" "✓ destructive-cmd-ask 훅 파일 실재(~/.claude/hooks/destructive-cmd-ask.sh — 등록이 직접 실행하지 않아 실행 비트 불필요)"
run5e e7 obs block noexec
has   "E7 hook-obs 래퍼 꼴 + 실행 비트 없음 = 실행권한 경고" "⚠ destructive-cmd-ask 훅 파일 실행권한 없음(등록이 직접 실행한다): ~/.claude/hooks/destructive-cmd-ask.sh"
has   "E7 실행권한 경고 = 조치 문구" "실행한다): ~/.claude/hooks/destructive-cmd-ask.sh — chmod +x ~/.claude/hooks/destructive-cmd-ask.sh"
run5e e8 homevar block exec
hasnt "E8 \${HOME}/ 꼴 등록 = 파일 없음 경고 없음" "훅 파일 없음"
has   "E8 \${HOME}/ 꼴 등록 = 경로를 풀어 실재 확인" "✓ destructive-cmd-ask 훅 파일 실재·실행 가능(~/.claude/hooks/destructive-cmd-ask.sh)"
run5e e6 obs block exec
has   "E6 hook-obs 래퍼 꼴 등록에서도 경로를 뽑는다" "✓ destructive-cmd-ask 훅 파일 실재·실행 가능(~/.claude/hooks/destructive-cmd-ask.sh)"
hasnt "E6 래퍼 꼴 = 파일 없음 경고 없음" "훅 파일 없음"
run5e e9 unreg block exec
has   "E9 등록 없음 = 경고" "⚠ destructive-cmd-ask 가 PreToolUse 에 등록돼 있지 않음"
has   "E9 등록 없음 = 조치 문구" "— 킷 템플릿 global/settings.json.template 의 destructive-cmd-ask 등록 객체(matcher·onFailure 포함)를 머신 토큰(__HOME__ 등)을 치환한 뒤(bootstrap-machine.sh 의 subst 와 같은 치환) 라이브 settings.json 의 hooks.PreToolUse 에 넣는다"
hasnt "E9 등록 없음 = bootstrap 재실행 안내 없음" "bootstrap-machine.sh 재실행"

# --- 템플릿의 실패 시 차단 등록 전부(G) ---
mkc g1 "$TPL3"; hk destructive-cmd-ask.sh; hk git-push-guard.sh; hk mvn-am-guard.sh
live '{hooks:{PreToolUse:[$D, {matcher:"Bash",hooks:[{type:"command",command:"~/.claude/hooks/mvn-am-guard.sh"},{type:"command",command:"~/.claude/hooks/git-push-guard.sh"}]}]}}'
go
has   "G1 다른 차단 훅의 onFailure 없음 = 경고" '⚠ git-push-guard 등록에 "onFailure": "block" 없음(1건)'
has   "G1 차단 훅 미등록 = 경고" "⚠ write-overwrite-guard 가 PreToolUse 에 등록돼 있지 않음(킷 템플릿의 실패 시 차단 등록)"
has   "G1 미등록 조치 = 그 이벤트 · 라이브 편집 절차" "라이브 settings.json 의 hooks.PreToolUse 에 넣는다(라이브 편집 = 킷 scripts/live-edit.sh)"
has   "G1 정합한 차단 훅 = ✓" "✓ destructive-cmd-ask 등록이 실패 시 차단(onFailure=block)"
has   "G1 다른 차단 훅의 파일 판정" "✓ git-push-guard 훅 파일 실재·실행 가능(~/.claude/hooks/git-push-guard.sh)"
hasnt "G1 차단 아닌 등록은 보지 않음" "mvn-am-guard"
hasnt "G1 bootstrap 재실행 안내 없음" "bootstrap-machine.sh 재실행"
mkc g2 "$TPL3"; hk destructive-cmd-ask.sh; hk write-overwrite-guard.sh 644
live '{hooks:{PreToolUse:[$D, {matcher:"Bash",hooks:[{type:"command",command:"~/.claude/hooks/git-push-guard.sh",onFailure:"block"}]},
  {matcher:"Write",hooks:[{type:"command",command:"~/.claude/hooks/write-overwrite-guard.sh",onFailure:"block"}]}]}}'
go
has   "G2 차단 훅 파일 없음 + 조치" "⚠ git-push-guard 등록이 가리키는 훅 파일 없음: ~/.claude/hooks/git-push-guard.sh — 등록의 경로가 맞으면 킷 global/hooks/git-push-guard.sh 를 머신 토큰을 치환해(bootstrap-machine.sh 의 subst) 그 자리에 설치하고"
has   "G2 직접 실행 + 실행 비트 없음" "⚠ write-overwrite-guard 훅 파일 실행권한 없음(등록이 직접 실행한다): ~/.claude/hooks/write-overwrite-guard.sh — chmod +x ~/.claude/hooks/write-overwrite-guard.sh"
has   "G2 onFailure 정합" "✓ git-push-guard 등록이 실패 시 차단(onFailure=block)"
hasnt_h "G2 [5h] 는 [5e] 가 본 파일을 다시 보지 않음(없음)" "git-push-guard"
hasnt_h "G2 [5h] 는 [5e] 가 본 파일을 다시 보지 않음(실행권한)" "write-overwrite-guard"
mkc g3 "$TPL3"; hk destructive-cmd-ask.sh; hk git-push-guard.sh 644; hk write-overwrite-guard.sh
live '{hooks:{PreToolUse:[$D, {matcher:"Bash",hooks:[{type:"command",command:"bash ~/.claude/hooks/git-push-guard.sh",onFailure:"block"}]},
  {matcher:"Write",hooks:[{type:"command",command:"~/.claude/hooks/write-overwrite-guard.sh",onFailure:"block"}]}],
  Stop:[{hooks:[{type:"command",command:"~/.claude/hooks/git-push-guard.sh"}]}]}}'
go
has   "G3 차단 등록은 bash 로 · 다른 이벤트 등록이 직접 실행 = 실행권한 경고" "⚠ git-push-guard 훅 파일 실행권한 없음(등록이 직접 실행한다): ~/.claude/hooks/git-push-guard.sh"
hasnt_h "G3 [5h] 는 [5e] 가 판정한 토큰을 다시 보지 않음" "git-push-guard"
mkc g4 "$TPL3"; hk destructive-cmd-ask.sh; hk git-push-guard.sh; hk write-overwrite-guard.sh
live '{hooks:{PreToolUse:[$D, {matcher:"Write",hooks:[{type:"command",command:"~/.claude/hooks/write-overwrite-guard.sh",onFailure:"block"}]}],
  PostToolUse:[{matcher:"Bash",hooks:[{type:"command",command:"~/.claude/hooks/git-push-guard.sh",onFailure:"block"}]}]}}'
go
has   "G4 다른 이벤트에만 등록 = 템플릿 이벤트 미등록 경고" "⚠ git-push-guard 가 PreToolUse 에 등록돼 있지 않음"
mkc g5 "$TPL3"; hk destructive-cmd-ask.sh; hk write-overwrite-guard.sh
live '{hooks:{PreToolUse:[$D, {matcher:"Bash",hooks:[{type:"command",command:"bash \"$CLAUDE_PROJECT_DIR\"/.claude/hooks/git-push-guard.sh",onFailure:"block"}]},
  {matcher:"Write",hooks:[{type:"command",command:"~/.claude/hooks/write-overwrite-guard.sh>/dev/null",onFailure:"block"}]}]}}'
go
has   "G5 풀 수 없는 변수 경로 = 판정 불가 경고" '⚠ git-push-guard 등록의 훅 파일 경로를 풀 수 없음($CLAUDE_PROJECT_DIR/.claude/hooks/git-push-guard.sh — ~·$HOME 밖의 변수나 상대경로) — 훅 파일 실재 판정 불가'
has   "G5 command 에서 경로를 못 뽑음 = 판정 불가 경고" "⚠ write-overwrite-guard 등록 command 에서 훅 파일 경로(…/write-overwrite-guard.sh)를 못 뽑음 — 훅 파일 실재 판정 불가"
# G8 /hooks/<이름> 경로가 없는 command = command 전체를 이름으로(bootstrap hnames 와 같은 판정) — 등록으로 보고 경로는 판정 불가
mkc g8 "$TPL3"; hk destructive-cmd-ask.sh; hk write-overwrite-guard.sh
live '{hooks:{PreToolUse:[$D, {matcher:"Bash",hooks:[{type:"command",command:"git-push-guard.sh",onFailure:"block"}]},
  {matcher:"Write",hooks:[{type:"command",command:"~/.claude/hooks/write-overwrite-guard.sh",onFailure:"block"}]}]}}'
go
has   "G8 맨 이름 command = 등록으로 보고 경로 판정 불가" '⚠ git-push-guard 등록의 훅 파일 경로를 풀 수 없음(git-push-guard.sh — ~·$HOME 밖의 변수나 상대경로) — 훅 파일 실재 판정 불가'
hasnt "G8 맨 이름 command = 미등록으로 말하지 않음" "git-push-guard 가 PreToolUse 에 등록돼 있지 않음"
# 입력 검증 — 템플릿을 못 읽으면 판정 불가(✓ 판정을 내지 않는다)
for x in 'tnone|-' 'tbroken|{"hooks":' 'tshape|{"hooks":{"PreToolUse":{}}}'; do
  mkc "${x%%|*}" "${x#*|}"; hk destructive-cmd-ask.sh; live '{hooks:{PreToolUse:[$D]}}'; go
  has   "G6 ${x%%|*} 템플릿을 못 읽음 = 판정 불가" "⚠ 킷 템플릿(global/settings.json.template)을 못 읽음(없음·JSON 깨짐·hooks 가 이벤트별 배열·훅 객체 꼴이 아님) — 실패 시 차단 등록 판정 불가"
  hasnt "G6 ${x%%|*} 판정 불가면 차단 판정 ✓ 없음" "등록이 실패 시 차단"
done
mkc tnoname '{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"guard","onFailure":"block"}]}]}}'; live '{hooks:{PreToolUse:[]}}'; go
has   "G6 템플릿 차단 등록에서 훅 파일 이름을 못 뽑음 = 판정 불가" "⚠ 킷 템플릿의 실패 시 차단 등록(hooks.PreToolUse)에서 훅 파일 이름(/hooks/<이름>.sh 등)을 못 뽑음 — 그 등록은 판정 불가"
mkc tempty '{"hooks":{}}'; live '{hooks:{}}'; go
has   "G6 템플릿에 차단 등록 없음 = 대상 없음 ✓" "✓ 킷 템플릿에 실패 시 차단 등록(onFailure=block) 없음 — 대조 대상 없음"
mkc lshape "$TPL3"; printf '{"hooks":[1]}\n' > "$H/.claude/settings.json"; go
has   "G7 라이브 hooks 꼴 깨짐 = 판정 불가" "⚠ 라이브 settings.json 의 hooks 를 이벤트별 배열·훅 객체 꼴로 못 읽음(JSON 깨짐·형식) — 실패 시 차단 등록·destructive-cmd-ask matcher 판정 불가"
hasnt "G7 판정 불가면 미등록으로 말하지 않음" "등록돼 있지 않음"
mkc lnone "$TPL3"; go
has   "G7 라이브 settings.json 없음 = 판정 불가" "⚠ 라이브 settings.json 없음 — 실패 시 차단 등록·destructive-cmd-ask matcher 판정 불가"

# --- 실제 킷 템플릿(R) — 새 머신 상태(라이브 = 템플릿을 HOME 으로 치환 · 차단 훅 파일 설치)면 [5e] 경고 0 ---
mkc r1 -; cp "$HERE/global/settings.json.template" "$K/global/settings.json.template"
sed "s#__HOME__#$H#g" "$HERE/global/settings.json.template" > "$H/.claude/settings.json"
hk destructive-cmd-ask.sh; hk git-push-guard.sh; hk write-overwrite-guard.sh
go
hasnt "R1 실제 템플릿 그대로 = [5e] 경고 없음" "⚠"
has   "R1 destructive-cmd-ask 차단" "✓ destructive-cmd-ask 등록이 실패 시 차단(onFailure=block)"
has   "R1 git-push-guard 차단" "✓ git-push-guard 등록이 실패 시 차단(onFailure=block)"
has   "R1 write-overwrite-guard 차단" "✓ write-overwrite-guard 등록이 실패 시 차단(onFailure=block)"

echo "Tests run: $T, passed: $P, failed: $F"
[ "$T" -gt 0 ] && [ "$F" -eq 0 ]
