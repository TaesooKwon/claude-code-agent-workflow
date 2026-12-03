#!/usr/bin/env bash
# hook-policy: 강제=안내 · 도구부재=통과
# SessionStart — 층 A(git 훅) 설치 점검. 커밋 내용 게이트는 git 훅 층에서 돌기 때문에, 스텁이 없거나(새 clone·.git/hooks 초기화)
# 실행 비트가 빠졌거나 core.hooksPath 로 무효화되면 에이전트 커밋이 게이트 없이 조용히 통과한다 → 세션 머리에 알린다.
# 판정 = install-git-hooks.sh --check 의 rc(0 = 설치됨). 차단 아님. 점검 자체를 못 하면(레포 아님·jq 없음) 무출력 exit 0.
# 설치 스크립트 자체가 없으면 미설치로 알린다 — 커밋 게이트를 settings(PreToolUse)에서 층 A 로 옮긴 레포에선
#   스크립트 누락(훅 디렉터리만 복사한 부트스트랩)이 곧 커밋 게이트 0 이다.
# 레포별 게이트 목록(메인 트리 .claude/hooks/git/gates.local)이 있으면 디스패처의 --gates-local 모드로 받은 적용 요약
#   (또는 판독 불가 사유 — 그 상태면 다음 에이전트 커밋이 막힌다)을 함께 낸다. 이것도 차단 아님.
set -u
proj="${CLAUDE_PROJECT_DIR:-}"
[ -n "$proj" ] || exit 0
chk="$proj/.claude/scripts/install-git-hooks.sh"
command -v jq >/dev/null 2>&1 || exit 0
git -C "$proj" rev-parse --git-dir >/dev/null 2>&1 || exit 0
_clean() { printf '%s\n' "$1" | head -n 1 | LC_ALL=C tr -d '\000-\010\013-\037\177' | cut -c1-300; }

gl=''
main_top=$(cd "$(git -C "$proj" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/.." 2>/dev/null && pwd -P) || main_top=''
if [ -n "$main_top" ] && { [ -e "$main_top/.claude/hooks/git/gates.local" ] || [ -L "$main_top/.claude/hooks/git/gates.local" ]; }; then
  # 옛 디스패처는 --gates-local 을 모르고 commit 모드로 게이트를 돌린다 — 지원 표식이 없으면 부르지 않는다.
  if ! grep -qF -- '--gates-local)' "$main_top/.claude/hooks/git/pre-commit" 2>/dev/null; then
    # ponytail: 디스패처 부재·읽기 불가도 이 문구로 나온다(그때는 아래 --check 미설치 안내가 함께 나온다) / 업그레이드 = grep rc 2 분기.
    gl="[층 A] gates.local 이 있으나 디스패처가 gates.local 을 모르는 판이라 적용되지 않는다 — 킷 agent-scaffold/claude/hooks/lib/gates-local.sh → .claude/hooks/lib/, 그다음 킷 hooks/git/pre-commit → .claude/hooks/git/ 복사"
  elif glout=$(cd "$proj" 2>/dev/null && CLAUDECODE=1 bash "$main_top/.claude/hooks/git/pre-commit" --gates-local 2>&1); then
    gl=$(_clean "$glout")
  else
    gl="[층 A] gates.local 판독 불가 — 고치기 전까지 에이전트 커밋이 막힌다: $(_clean "$glout")"
  fi
fi

if [ -f "$chk" ]; then
  if err=$(cd "$proj" 2>/dev/null && bash "$chk" --check 2>&1 >/dev/null); then
    [ -n "$gl" ] || exit 0
    jq -n --arg c "$gl" --arg s "$gl" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$c}, systemMessage:$s}' 2>/dev/null || true
    exit 0
  fi
else
  err="설치 스크립트 부재: .claude/scripts/install-git-hooks.sh (킷 agent-scaffold/claude/scripts/ 에서 복사한 뒤 실행)"
fi
# 사유 첫 줄만 싣는다(경로·설정 이름 수준 — 제어문자 제거·길이 상한).
why=$(_clean "$err")
ctx="[층 A git 훅 미설치·무효] 에이전트 커밋이 커밋 내용 게이트(git pre-commit 층)를 거치지 않는 상태입니다. 사유: ${why:-(점검 출력 없음)}
조치: bash .claude/scripts/install-git-hooks.sh (core.hooksPath·남의 훅·깨진 링크가 사유면 그 원인을 사용자와 먼저 정리). 커밋 전에 사용자에게 이 상태를 알리세요.${gl:+
$gl}"
msg="[층 A git 훅] 미설치·무효 — bash .claude/scripts/install-git-hooks.sh${gl:+
$gl}"
jq -n --arg c "$ctx" --arg s "$msg" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$c}, systemMessage:$s}' 2>/dev/null || true
exit 0
