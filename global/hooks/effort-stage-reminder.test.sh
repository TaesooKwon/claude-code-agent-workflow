#!/usr/bin/env bash
# effort-stage-reminder.sh — 진입 신호에만 1회 상기, 그 밖은 무출력
H="${1:-$(dirname "$0")/effort-stage-reminder.sh}"; T="$(mktemp -d)"; trap 'rm -r "$T"' EXIT; pass=0; fail=0
run(){ printf '%s' "$1" | env -u CLAUDE_CONFIG_DIR HOME="$T/home" TMPDIR="$T" bash "$H"; }
runc(){ printf '%s' "$2" | env CLAUDE_CONFIG_DIR="$1" HOME="$T/home" TMPDIR="$T" bash "$H"; }
has(){ if printf '%s' "$1" | grep -qF -- "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $3"; fi; }
emp(){ if [ -z "$1" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL(무출력 기대): $2"; fi; }
sk(){ jq -nc --arg s "$1" --arg i "$2" '{tool_name:"Skill",tool_input:{skill:$s},session_id:$i}'; }
has "$(run "$(sk harness s1)")" "/effort high" "harness 진입 상기"
emp "$(run "$(sk harness s1)")" "같은 세션 2회째"
has "$(run "$(sk regress-example s2)")" "effort 단계" "regress-* 상기"
has "$(run "$(sk playwright-verify s3)")" "effort 단계" "playwright-verify 상기"
emp "$(run "$(sk memory-hygiene s4)")" "무관 스킬"
has "$(run "$(sk code-review s8)")" "code-review" "빌트인 code-review 진입 상기"
emp "$(run "$(sk simplify s9)")" "무관 스킬(simplify)"
has "$(run "$(jq -nc '{tool_name:"Workflow",tool_input:{scriptPath:"/r/.claude/workflows/commit-review.js"},session_id:"s5"}')")" "리뷰 워크플로" "commit-review 워크플로"
emp "$(run "$(jq -nc '{tool_name:"Workflow",tool_input:{script:"export const meta={name:\"x\"}"},session_id:"s6"}')")" "무관 워크플로"
emp "$(run "$(jq -nc '{tool_name:"Bash",tool_input:{command:"ls"},session_id:"s7"}')")" "Bash"
# effort.level — 이미 높은 단계(high·xhigh·max)면 침묵, 그 밖의 값이면 안내. 침묵한 호출은 세션 1회 표식을 남기지 않는다.
ske(){ jq -nc --arg s "$1" --arg i "$2" --arg l "$3" '{tool_name:"Skill",tool_input:{skill:$s},session_id:$i,effort:{level:$l}}'; }
emp "$(run "$(ske code-review e1 high)")" "effort high 침묵"
emp "$(run "$(ske code-review e2 xhigh)")" "effort xhigh 침묵"
emp "$(run "$(ske code-review e3 max)")" "effort max 침묵"
has "$(run "$(ske code-review e4 medium)")" "effort 단계" "effort medium 안내"
has "$(run "$(ske code-review e5 low)")" "effort 단계" "effort low 안내"
has "$(run "$(ske code-review e6 ultra)")" "effort 단계" "모르는 값은 안내"
has "$(run "$(ske code-review e1 medium)")" "effort 단계" "높은 단계에서 침묵한 세션이 낮아지면 그때 안내"
# 팀 좌석(CLAUDE_CONFIG_DIR 끝 / 를 뗀 값 = "$HOME/.claude-team")이면 침묵하고 표식도 남기지 않는다. 그 밖의 값은 안내.
emp "$(runc "$T/home/.claude-team" "$(sk code-review c1)")" "좌석 침묵"
emp "$(runc "$T/home/.claude-team/" "$(sk harness c2)")" "좌석 침묵(끝 /)"
[ ! -e "$T/effort-stage-c1" ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: 좌석 침묵이 표식을 남김"; }
has "$(run "$(sk code-review c1)")" "effort 단계" "좌석에서 침묵한 세션 id 라도 메인이면 안내"
has "$(runc "$T/home/.claude" "$(sk code-review c3)")" "effort 단계" "다른 설정 폴더 안내"
has "$(runc "$T/home/.claude-team2" "$(sk code-review c4)")" "effort 단계" "접두만 같은 값 안내"
has "$(runc "" "$(sk code-review c5)")" "effort 단계" "빈 값 안내"
has "$(runc "$T/home/.claude-team/x" "$(sk code-review c6)")" "effort 단계" "하위 폴더 안내"
echo "Tests run: $((pass+fail)), pass=$pass fail=$fail"; [ $fail -eq 0 ]
