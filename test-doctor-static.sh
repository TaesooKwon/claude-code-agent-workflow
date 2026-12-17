#!/usr/bin/env bash
# doctor.sh [5h] 정적 점검(훅 안의 위험 호출 · 등록 이벤트 이름·훅 파일 실재 · 허용 규칙에 박힌 비밀)과
# [5d] 모듈 훅 등록 속성(matcher·onFailure) 대조 시험 — 가짜 킷(doctor.sh 사본 · 가짜 템플릿 · 모듈 조각)과 가짜 HOME 으로 doctor 를 돌려
# 한 구간만 잘라 본다. 실제 ~/.claude 는 읽지 않는다. 기대 문자열은 리터럴.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/doctor-static.XXXXXX") || exit 1
trap 'case "$ROOT" in */doctor-static.*) rm -rf "$ROOT" ;; esac' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
T=0; P=0; F=0
OUT="$ROOT/out"; ALL="$ROOT/all"
MARK=Sup3rS3cretValue

# 케이스 폴더 준비 — $1 = 케이스 이름 → C(케이스)·K(가짜 킷)·H(가짜 HOME). 가짜 템플릿 = destructive-cmd-ask 의 실패 시 차단 등록 하나
#   (그 훅 파일 판정은 [5e] 몫 — [5h] 가 다시 보지 않는지 본다)
mk() { C="$ROOT/$1"; K="$C/kit"; H="$C/home"; mkdir -p "$K/global" "$H/.claude/hooks" "$H/projects"; cp "$HERE/doctor.sh" "$K/doctor.sh"
  printf '%s\n' '{"hooks":{"PreToolUse":[{"matcher":"Bash|mcp__.*-[Dd][Bb]__.*","hooks":[{"type":"command","command":"bash __HOME__/.claude/hooks/destructive-cmd-ask.sh","onFailure":"block"}]}]}}' > "$K/global/settings.json.template"; }
# doctor 실행 — $1 = 구간 머리([5h] 등), $2 = 다음 구간 머리. 전체 출력은 $ALL, 구간은 $OUT
run() {
  HOME="$H" SCRUB_NAMES_FILE="$C/none" PROJECTS_DIR="$H/projects" bash "$K/doctor.sh" > "$ALL" 2>&1
  sed -n "/=== \\[$1\\]/,/=== \\[$2\\]/p" "$ALL" | sed '1d;$d' > "$OUT"
}
has()  { T=$((T+1)); if grep -qF -- "$2" "$OUT"; then P=$((P+1)); else F=$((F+1)); printf 'FAIL %s (기대 [%s] 없음)\n' "$1" "$2"; sed 's/^/    | /' "$OUT"; fi; }
hasnt(){ T=$((T+1)); if grep -qF -- "$2" "$OUT"; then F=$((F+1)); printf 'FAIL %s ([%s] 있으면 안 됨)\n' "$1" "$2"; sed 's/^/    | /' "$OUT"; else P=$((P+1)); fi; }
hasnt_all(){ T=$((T+1)); if grep -qF -- "$2" "$ALL"; then F=$((F+1)); printf 'FAIL %s (전체 출력에 [%s] 있으면 안 됨)\n' "$1" "$2"; grep -nF -- "$2" "$ALL" | sed 's/^/    | /'; else P=$((P+1)); fi; }
hook() { printf '#!/bin/bash\nexit 0\n' > "$1"; chmod "${2:-755}" "$1"; }

# --- ① 위험 호출 ---
# S1 이 작업 트리의 킷 훅 원본 그대로 = 경고 없음(시험 파일은 점검이 제외한다)
mk s1
cp -R "$HERE/global/hooks/." "$H/.claude/hooks/"
cp -R "$HERE/global/modules/team-seat/hooks/." "$H/.claude/hooks/"
mkdir -p "$H/.claude/agent-scaffold/claude/hooks"; cp -R "$HERE/global/agent-scaffold/claude/hooks/." "$H/.claude/agent-scaffold/claude/hooks/"
printf '{"hooks":{}}\n' > "$H/.claude/settings.json"
run 5h 5i
hasnt "S1 킷 훅 원본 = 위험 호출 경고 없음" "위험 호출:"
has   "S1 킷 훅 원본 = ok 줄" "✓ 훅 안의 위험 호출(claude -p·nohup·disown) 없음"

# S2 양성·제외
mk s2
cat > "$H/.claude/hooks/bad.sh" <<'EOF'
#!/bin/bash
nohup sleep 9 &
exec nohup x
( foo & disown )
disown "$p"
claude -p "x"
"$HOME/.local/bin/claude" --print x
x && claude --model y -p z
# claude -p 주석은 호출이 아니다
DB_WRAPPERS='env|command|exec|time|nice|timeout|sudo|nohup|xargs|stdbuf'
      time|nice|nohup|env|command|exec|builtin|eval|caffeinate|sudo|if|then|do|else|elif|while|until|'!') ;;
EOF
mkdir -p "$H/.claude/agent-scaffold/claude/hooks/lib" "$H/.claude/hooks/node_modules/m"
cat > "$H/.claude/agent-scaffold/claude/hooks/lib/run.py" <<'EOF'
WRAP = {'env', 'command', 'exec', 'time', 'nice', 'timeout', 'nohup', 'sudo', 'stdbuf', 'xargs', 'builtin'}
os.system("claude -p hi")
EOF
printf '// nohup x\nconst a = 1;\n' > "$H/.claude/hooks/ok.js"
printf 'nohup sleep 9 &\n' > "$H/.claude/hooks/bad.test.sh"
printf 'nohup sleep 9 &\n' > "$H/.claude/hooks/old.bak.sh"
printf 'nohup sleep 9 &\n' > "$H/.claude/hooks/node_modules/m/x.js"
hook "$H/.claude/hooks/a.sh"
jq -n '{hooks:{Stop:[{hooks:[{type:"command",command:"bash ~/.claude/hooks/a.sh"},{type:"command",command:"nohup ~/.claude/hooks/a.sh &"}]}]}}' > "$H/.claude/settings.json"
run 5h 5i
has   "S2 nohup 줄" "⚠ 훅 안의 위험 호출: ~/.claude/hooks/bad.sh:2 (nohup)"
has   "S2 exec nohup" "⚠ 훅 안의 위험 호출: ~/.claude/hooks/bad.sh:3 (nohup)"
has   "S2 ( … & disown )" "⚠ 훅 안의 위험 호출: ~/.claude/hooks/bad.sh:4 (disown)"
has   "S2 disown \"\$p\"" "⚠ 훅 안의 위험 호출: ~/.claude/hooks/bad.sh:5 (disown)"
has   "S2 claude -p" "⚠ 훅 안의 위험 호출: ~/.claude/hooks/bad.sh:6 (claude-p)"
has   "S2 경로 붙은 claude --print" "⚠ 훅 안의 위험 호출: ~/.claude/hooks/bad.sh:7 (claude-p)"
has   "S2 && claude --model y -p" "⚠ 훅 안의 위험 호출: ~/.claude/hooks/bad.sh:8 (claude-p)"
hasnt "S2 주석 줄 = 호출 아님" "bad.sh:9 "
hasnt "S2 이름 목록(| 로 이음) = 호출 아님" "bad.sh:10 "
hasnt "S2 case 패턴 목록 = 호출 아님" "bad.sh:11 "
has   "S2 하위 폴더 .py" "⚠ 훅 안의 위험 호출: ~/.claude/agent-scaffold/claude/hooks/lib/run.py:2 (claude-p)"
hasnt "S2 파이썬 집합의 낱말 = 호출 아님" "run.py:1 "
hasnt "S2 // 주석 = 호출 아님" "ok.js"
hasnt "S2 시험 파일 제외" "bad.test.sh"
hasnt "S2 백업 제외" "old.bak.sh"
hasnt "S2 node_modules 제외" "node_modules"
has   "S2 등록 command 안의 nohup" "⚠ 등록 command 안의 위험 호출: ~/.claude/settings.json hooks.Stop[0].hooks[1] (nohup)"
hasnt "S2 깨끗한 등록 = 경고 없음" "hooks.Stop[0].hooks[0]"
hasnt "S2 경고가 있으면 ok 줄 없음" "✓ 훅 안의 위험 호출"

# --- ② 등록 이벤트 이름·훅 파일 실재 ---
mk s3
hook "$H/.claude/hooks/x.sh"; hook "$H/.claude/hooks/hook-obs.sh" 644; hook "$H/.claude/hooks/noexec.sh" 644; hook "$H/.claude/hooks/noexec2.sh" 644
hook "$H/.claude/hooks/destructive-cmd-ask.sh" 644; hook "$H/.claude/hooks/qnoexec.sh" 644
hook "$H/.claude/hooks/interp.js" 644; hook "$H/.claude/hooks/interp.py" 644
OBS='W=$HOME/.claude/hooks/hook-obs.sh; bash -n "$W" 2>/dev/null && exec bash "$W" ~/.claude/hooks/x.sh || exec ~/.claude/hooks/x.sh'
jq -n --arg obs "$OBS" '{hooks:{
  Stopp:[{hooks:[{type:"command",command:"bash ~/.claude/hooks/x.sh"}]}],
  Stop:[{hooks:[{type:"command",command:$obs},{type:"command",command:"bash ~/.claude/hooks/missing.sh"},
                {type:"command",command:"~/.claude/hooks/noexec.sh"},{type:"command",command:"bash ${HOME}/.claude/hooks/noexec2.sh"},
                {type:"command",command:"bash \"$CLAUDE_PROJECT_DIR\"/.claude/hooks/p.sh"},{type:"command",command:"bash hooks/rel.sh"},{type:"command",command:"\"$HOME/.claude/hooks/qnoexec.sh\""},
                {type:"command",command:"jq . ~/.claude/settings.json >/dev/null"},
                {type:"command",command:"node ~/.claude/hooks/interp.js"},{type:"command",command:"python3 ~/.claude/hooks/interp.py"}]}],
  PreToolUse:[{matcher:"Bash",hooks:[{type:"command",command:"~/.claude/hooks/destructive-cmd-ask.sh"}]}]}}' > "$H/.claude/settings.json"
run 5h 5i
has   "S3 이벤트 이름 오타" "⚠ settings.json hooks 의 이벤트 이름이 허용 목록 밖: Stopp — 오타면 고치고, 새 이벤트면 doctor.sh [5h] 의 HOOK_EVENTS 를 공식 hooks 문서 표로 갱신"
hasnt "S3 허용 목록 이벤트 = 경고 없음" "허용 목록 밖: Stop "
has   "S3 훅 파일 없음 + 조치" "⚠ 등록이 가리키는 훅 파일 없음: ~/.claude/hooks/missing.sh — 경로가 맞으면 킷 global/hooks(또는 모듈 hooks)의 같은 이름 훅을 머신 토큰을 치환해(bootstrap-machine.sh 의 subst) 그 자리에 설치하고, 틀렸으면 settings.json 의 그 등록 command 를 고친다"
hasnt "S3 인터프리터(node·python3)로 실행 + 실행 비트 없음 = 경고 없음" "hooks/interp."
has   "S3 직접 실행 + 실행 비트 없음" "⚠ 훅 파일 실행권한 없음(등록이 직접 실행한다): ~/.claude/hooks/noexec.sh — chmod +x ~/.claude/hooks/noexec.sh"
hasnt "S3 bash \${HOME}/ 꼴 = 실행권한 불필요" "noexec2.sh"
has   "S3 따옴표 친 \$HOME 경로 직접 실행 + 실행 비트 없음" "⚠ 훅 파일 실행권한 없음(등록이 직접 실행한다): ~/.claude/hooks/qnoexec.sh"
hasnt "S3 hook-obs 래퍼 변수 대입 = 실행권한 불필요" "hook-obs.sh"
hasnt "S3 래퍼 꼴의 실재·실행 가능 훅 = 경고 없음" "hooks/x.sh"
hasnt "S3 풀 수 없는 변수 = 판정 안 함" "p.sh"
hasnt "S3 상대경로 = 판정 안 함" "rel.sh"
hasnt "S3 .json 을 .js 로 자르지 않음" "settings.js "
hasnt "S3 destructive-cmd-ask 는 [5e] 몫" "destructive-cmd-ask"
mk s4
hook "$H/.claude/hooks/x.sh"
jq -n '{hooks:{Stop:[{hooks:[{type:"command",command:"bash ~/.claude/hooks/x.sh"}]}]}}' > "$H/.claude/settings.json"
run 5h 5i
has   "S4 정상 = ok 줄" "✓ 등록 이벤트 이름·훅 파일 실재·실행권한 정합(템플릿의 실패 시 차단 등록이 가리키는 훅 파일은 [5e])"
# S9 [5h] 가 다시 보지 않는 것 = [5e] 가 판정한 토큰뿐 — 같은 차단 등록 command 의 다른 토큰·같은 이름의 다른 경로는 [5h] 가 본다
mk s9
jq -n '{hooks:{PreToolUse:[{matcher:"Bash",hooks:[{type:"command",onFailure:"block",
  command:"W=$HOME/.claude/hooks/hook-obs.sh; bash -n \"$W\" 2>/dev/null && exec bash \"$W\" bash ~/.claude/hooks/destructive-cmd-ask.sh || exec bash ~/.claude/hooks/destructive-cmd-ask.sh"}]}],
  Stop:[{hooks:[{type:"command",command:"bash ~/.claude/hooks/sub/destructive-cmd-ask.sh"}]}]}}' > "$H/.claude/settings.json"
run 5h 5i
has   "S9 차단 등록 command 안의 다른 토큰(hook-obs.sh)" "⚠ 등록이 가리키는 훅 파일 없음: ~/.claude/hooks/hook-obs.sh"
has   "S9 [5e] 가 판정하지 않은 같은 이름의 다른 경로" "⚠ 등록이 가리키는 훅 파일 없음: ~/.claude/hooks/sub/destructive-cmd-ask.sh"
hasnt "S9 [5e] 가 판정한 토큰(파일 없음)은 다시 보지 않음" "hooks/destructive-cmd-ask.sh"
mk s5
printf '{"hooks":[1]}\n' > "$H/.claude/settings.json"
run 5h 5i
has   "S5 hooks 형식 깨짐 = 판정 불가" "⚠ 라이브 settings.json 의 hooks 를 이벤트별 배열·훅 객체 꼴로 못 읽음(JSON 깨짐·형식) — 등록 command·이벤트 이름 점검 판정 불가"
hasnt "S5 판정 불가면 ok 줄 없음" "✓ 등록 이벤트 이름"
mk s6
printf '{"hooks": {' > "$H/.claude/settings.json"
run 5h 5i
has   "S6 JSON 깨짐 = 판정 불가" "등록 command·이벤트 이름 점검 판정 불가"
has   "S6 JSON 깨짐 = 허용 규칙도 판정 불가" "⚠ 허용 규칙 비밀 점검 판정 불가(JSON 을 못 읽음): ~/.claude/settings.json"

# --- ③ 허용 규칙에 박힌 비밀 ---
mk s7
# URL 자격 꼴의 @ 는 jq 인자로 조립한다 — 원문에 "://사용자:값@" 꼴이 그대로 있으면 킷 pre-push 시크릿 검사에 걸린다(값은 표지라도 꼴로 판정).
jq -n --arg m "$MARK" --arg at "@" '{hooks:{}, permissions:{allow:[
  "Bash(export PGPASSWORD=\($m) psql:*)",
  "Bash(curl -H '"'"'Authorization: Bearer \($m)'"'"' https://h/x)",
  "Bash(gh auth token:*)",
  "Bash(export TOKEN=$TOKEN)",
  "Bash(git status)",
  "Bash(mysql -uroot -p\($m) db)",
  "Bash(curl https://u:\($m)\($at)h/x)",
  "Bash(echo password=\($m))",
  "Bash(sshpass -p \($m) ssh h)",
  "Bash(x --password \($m))",
  "Bash(echo ghp_\($m))",
  "Bash(mysql -u root -p:*)",
  "Bash(echo Password=*)",
  "Bash(echo api_key=${KEY})"]}}' > "$H/.claude/settings.json"
mkdir -p "$H/projects/p1/.claude" "$H/projects/p2/.claude" "$H/projects/p3/.claude" "$H/projects/p4/.claude"
printf '{"permissions":"oops"}\n' > "$H/projects/p4/.claude/settings.json"
mkdir -p "$H/projects/p5/.claude"; printf '{"permissions":false}\n' > "$H/projects/p5/.claude/settings.json"
jq -n --arg m "$MARK" '{permissions:{allow:["Bash(git log)","Bash(echo sk-ant-\($m))"]}}' > "$H/projects/p1/.claude/settings.local.json"
printf '{"permissions":{"allow":"Bash(x)"}}\n' > "$H/projects/p2/.claude/settings.json"
printf '{"permissions":{"deny":["Bash(rm:*)"]}}\n' > "$H/projects/p3/.claude/settings.json"
run 5h 5i
has   "S7 permissions 가 객체가 아님 = 판정 불가" "⚠ 허용 규칙 비밀 점검 판정 불가(최상위·permissions 가 객체가 아니거나 allow 가 문자열 배열이 아님): ~/projects/p4/.claude/settings.json"
has   "S7 permissions 가 false = 판정 불가" "문자열 배열이 아님): ~/projects/p5/.claude/settings.json"
has   "S7 환경변수형(대입형과 겹침)" "⚠ 허용 규칙에 비밀 꼴: ~/.claude/settings.json permissions.allow[0] (대입형,환경변수형)"
has   "S7 헤더" "~/.claude/settings.json permissions.allow[1] (헤더(Authorization))"
hasnt "S7 token:* = 와일드카드뿐" "permissions.allow[2] "
hasnt "S7 TOKEN=\$TOKEN = 변수뿐" "permissions.allow[3] "
hasnt "S7 무관 규칙" "permissions.allow[4] "
has   "S7 mysql -p<값>" "~/.claude/settings.json permissions.allow[5] (옵션형(mysql -p<값>))"
has   "S7 URL 자격" "~/.claude/settings.json permissions.allow[6] (URL 자격)"
has   "S7 대입형" "~/.claude/settings.json permissions.allow[7] (대입형)"
has   "S7 sshpass -p" "~/.claude/settings.json permissions.allow[8] (옵션형(sshpass -p))"
has   "S7 --password" "~/.claude/settings.json permissions.allow[9] (옵션형(--password))"
has   "S7 키 접두" "~/.claude/settings.json permissions.allow[10] (키 접두)"
hasnt "S7 mysql -p:* = 값 없음" "permissions.allow[11] "
hasnt "S7 Password=* = 와일드카드뿐" "permissions.allow[12] "
hasnt "S7 api_key=\${KEY} = 변수뿐" "permissions.allow[13] "
has   "S7 프로젝트 settings.local.json" "⚠ 허용 규칙에 비밀 꼴: ~/projects/p1/.claude/settings.local.json permissions.allow[1] (키 접두)"
hasnt "S7 프로젝트 무관 규칙" "settings.local.json permissions.allow[0] "
has   "S7 allow 가 배열 아님 = 판정 불가" "⚠ 허용 규칙 비밀 점검 판정 불가(최상위·permissions 가 객체가 아니거나 allow 가 문자열 배열이 아님): ~/projects/p2/.claude/settings.json"
hasnt "S7 allow 키 없음 = 대상 없음" "projects/p3/"
hasnt_all "S7 비밀 표지 값이 doctor 전체 출력에 없음" "$MARK"
hasnt_all "S7 규칙 문자열이 doctor 전체 출력에 없음" "PGPASSWORD"
mk s8
jq -n '{hooks:{}, permissions:{allow:["Bash(git status)","Bash(gh auth token:*)"]}}' > "$H/.claude/settings.json"
run 5h 5i
has   "S8 비밀 없음 = ok 줄" "✓ 허용 규칙에 비밀 꼴 없음(settings 파일 1개)"

# --- [5d] 모듈 훅 등록 속성 대조 ---
# $1 = 케이스 이름, $2 = 라이브 hooks 객체(JSON)
run5d() {
  mk "$1"
  local m="$K/global/modules/team-seat"
  mkdir -p "$m/hooks" "$H/.claude-team"
  hook "$m/hooks/g.sh"; hook "$m/hooks/s.sh"; cp "$m/hooks/g.sh" "$m/hooks/s.sh" "$H/.claude/hooks/"
  printf '%s\n' '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"__HOME__/.claude/hooks/g.sh","onFailure":"block"}]}],"SessionStart":[{"hooks":[{"type":"command","command":"bash __HOME__/.claude/hooks/s.sh"}]}]}}' > "$m/settings.hooks.json"
  printf '{"hooks":%s}\n' "$2" > "$H/.claude/settings.json"
  run 5d 5e
}
SS='"SessionStart":[{"hooks":[{"type":"command","command":"bash ~/.claude/hooks/s.sh"}]}]'
OBSG='W=$HOME/.claude/hooks/hook-obs.sh; bash -n \"$W\" 2>/dev/null && exec bash \"$W\" ~/.claude/hooks/g.sh || exec ~/.claude/hooks/g.sh'
run5d d1 "{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"$OBSG\",\"onFailure\":\"block\"}]}],$SS}"
hasnt "D1 속성 같음(래퍼 꼴 command·matcher 없는 그룹) = 경고 없음" "등록 속성이 패키지와 다름"
hasnt "D1 미등록 경고 없음" "모듈 훅 미등록"
run5d d2 "{\"PreToolUse\":[{\"matcher\":\"Bash|Edit\",\"hooks\":[{\"type\":\"command\",\"command\":\"~/.claude/hooks/g.sh\",\"onFailure\":\"block\"}]}],$SS}"
has   "D2 matcher 다름" '⚠ 모듈 훅 등록 속성이 패키지와 다름: PreToolUse → g.sh (matcher 라이브 "Bash|Edit" · 패키지 "Bash") — INSTALL.md 7단계의 갱신 절차'
run5d d3 "{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"~/.claude/hooks/g.sh\"}]}],$SS}"
has   "D3 onFailure 없음" '⚠ 모듈 훅 등록 속성이 패키지와 다름: PreToolUse → g.sh (onFailure 라이브 null · 패키지 "block") — INSTALL.md 7단계의 갱신 절차'
run5d d4 "{\"PreToolUse\":[{\"matcher\":\"Edit\",\"hooks\":[{\"type\":\"command\",\"command\":\"~/.claude/hooks/g.sh\",\"onFailure\":\"block\"}]},{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"~/.claude/hooks/g.sh\",\"onFailure\":\"block\"}]}],$SS}"
hasnt "D4 여러 등록 중 하나가 일치 = 경고 없음" "등록 속성이 패키지와 다름"
run5d d5 "{\"PreToolUse\":[{\"matcher\":\"Edit\",\"hooks\":[{\"type\":\"command\",\"command\":\"~/.claude/hooks/g.sh\",\"onFailure\":\"block\"}]},{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"~/.claude/hooks/g.sh\"}]}],$SS}"
has   "D5 두 속성이 같은 등록에서 함께 일치하지 않음" "⚠ 모듈 훅 등록 속성이 패키지와 다름: PreToolUse → g.sh (matcher·onFailure 가 같은 등록에서 함께 일치하지 않음)"
run5d d6 "{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"~/.claude/hooks/g.sh\",\"onFailure\":\"block\"}]}],\"SessionStart\":[{\"matcher\":\"startup\",\"hooks\":[{\"type\":\"command\",\"command\":\"bash ~/.claude/hooks/s.sh\"}]}]}"
has   "D6 조각에 없는 matcher 가 라이브에 있음" '⚠ 모듈 훅 등록 속성이 패키지와 다름: SessionStart → s.sh (matcher 라이브 "startup" · 패키지 "")'

echo "Tests run: $T, passed: $P, failed: $F"
[ "$T" -gt 0 ] && [ "$F" = 0 ]
