#!/usr/bin/env bash
# scan.sh 시험 — 가짜 HOME(전역 규약·좌석 규약·프로젝트 memory)과 가짜 레포(CLAUDE.md)로 [6] 승격 후보 섹션을 단언한다.
#   유형 판정 = frontmatter metadata: 아래 들여쓴 type: · 기대값은 리터럴 파일명.
# 실행: bash scan.test.sh   (다른 사본을 시험하려면 S=<scan.sh 경로> bash scan.test.sh)
set -u
SCAN="${S:-$(cd "$(dirname "$0")" && pwd)/scan.sh}"
[ -f "$SCAN" ] || { echo "스크립트 없음: $SCAN"; exit 2; }
T=$(mktemp -d "${TMPDIR:-/tmp}/memhyg-test.XXXXXX") || exit 2
T=$(cd "$T" && pwd -P) || exit 2
trap 'rm -rf "$T"' EXIT
run=0; passed=0
ok() { run=$((run + 1)); if [ "$1" = 0 ]; then passed=$((passed + 1)); else echo "FAIL: $2"; fi; }

FH="$T/home"; REPO="$T/repo"
MEM="$FH/.claude/projects/$(printf '%s' "$REPO" | sed 's#/#-#g')/memory"
mkdir -p "$MEM" "$REPO" "$FH/.claude-team"
printf '# 전역\n- 규칙 [[fb-in-global]]\n- 글자 하나가 다른 이름 fb-zxdot\n' > "$FH/.claude/CLAUDE.md"
printf '# 레포\n- 규칙 [[fb-in-repo]]\n' > "$REPO/CLAUDE.md"
printf '# 좌석\n- 규칙 fb-in-seat\n' > "$FH/.claude-team/rules-lite.md"

# mk <파일명> <유형 표기: meta:<값> | top:<값>> <본문>
mk() {
  local f="$MEM/$1" t="$2" body="$3"
  {
    echo '---'; echo "name: ${1%.md}"; echo 'description: "표본"'
    case "$t" in
      meta:*) echo 'metadata:'; echo '  node_type: memory'; echo "  type: ${t#meta:}" ;;
      top:*)  echo "type: ${t#top:}" ;;
    esac
    echo '---'; echo; printf '%s\n' "$body"
  } > "$f"
}
mk fb-p1.md        meta:feedback '커밋 전에 항상 대조한다.'
mk fb-p2.md        meta:feedback '반드시 막는다 — 집행 = guard-x.sh 훅.'
mk fb-in-global.md meta:feedback '절대 하지 않는다.'
mk fb-in-repo.md   meta:feedback '필수 절차다.'
mk fb-in-seat.md   meta:feedback '말 것.'
mk fb-soft.md      meta:feedback '가능하면 먼저 살펴본다.'
# 이름이 다른 포인터·색인 항목의 일부인 파일(fb-in ⊂ fb-in-global) — 부분 일치로 '규약에 있음'·'색인에 있음'이 되면 안 된다
mk fb-in.md        meta:feedback '항상 대조한다.'
mk proj-abs.md     meta:project  '항상 이렇게 한다.'
mk fb-toplevel.md  top:feedback  '항상 이렇게 한다.'
# 절대 표지가 description 에만 있고 본문엔 없음 → A 불충족
{ echo '---'; echo 'name: fb-desc-only'; echo 'description: "금지 규칙처럼 보이는 설명"'; echo 'metadata:'; echo '  type: feedback'; echo '---'; echo; echo '평범한 메모.'; } > "$MEM/fb-desc-only.md"
# 이름에 정규식 특수문자(.)가 든 파일 — 규약에 글자 하나가 다른 이름(fb-zxdot)이 있어도 '규약에 있음'이 되면 안 된다
mk fb-z.dot.md     meta:feedback '항상 대조한다.'
{ echo '# 색인'
  for n in fb-p1 fb-p2 fb-in-global fb-in-repo fb-in-seat proj-abs fb-toplevel fb-z.dot; do echo "- [$n]($n.md) — 표본"; done
  echo "- [옛 항목](old-fb-soft.md) — 이름 끝이 fb-soft.md 와 같은 다른 파일(부분 일치로 fb-soft.md 가 색인된 것으로 보이면 안 된다)"
} > "$MEM/MEMORY.md"

# sec <출력> <소제목 일부> → 그 소제목 아래 파일명 목록(다음 [ 소제목 또는 섹션 끝까지, 공백 구분 한 줄)
sec() { printf '%s\n' "$1" | awk -v h="$2" '
  /^--- \[6\]/ { in6 = 1; next }
  in6 && /^=== / { exit }
  in6 && index($0, h) { on = 1; next }
  in6 && on && /^  \[/ { exit }
  in6 && on { gsub(/^[[:space:]]+/, ""); if ($0 != "") printf "%s%s", (n++ ? " " : ""), $0 }
  END { print "" }'; }

out=$(env HOME="$FH" bash "$SCAN" "$REPO" 2>&1); rc=$?
[ "$rc" = 0 ]; ok $? "종료코드 0(기존과 같음)"
for h in '--- [1]' '--- [2]' '--- [3]' '--- [4]' '--- [5]'; do
  printf '%s' "$out" | grep -qF -- "$h"; ok $? "기존 섹션 유지: $h"
done
printf '%s' "$out" | grep -qF -- '--- [6]'; ok $? "[6] 섹션 출력"
[ "$(sec "$out" '[1순위')" = 'fb-in.md fb-p1.md fb-z.dot.md' ]; ok $? "1순위 = fb-in.md fb-p1.md fb-z.dot.md (실제: $(sec "$out" '[1순위'))"
[ "$(sec "$out" '[2순위')" = 'fb-p2.md' ]; ok $? "2순위 = fb-p2.md (실제: $(sec "$out" '[2순위'))"
[ "$(sec "$out" '[MEMORY.md 색인에 없는')" = 'fb-desc-only.md fb-in.md fb-soft.md' ]; ok $? "색인 누락 = fb-desc-only.md fb-in.md fb-soft.md (실제: $(sec "$out" '[MEMORY.md 색인에 없는'))"
! printf '%s' "$out" | grep -qF -- '건너뜀'; ok $? "규약 파일이 전부 있으면 건너뜀 표시 없음"
! printf '%s' "$out" | grep -qF -- '커밋 전에 항상'; ok $? "memory 본문을 출력하지 않음"

# 좌석 규약 부재 → 그 조건은 건너뛰고 사실을 출력, 좌석 규약에만 있던 슬러그는 1순위로 올라온다
rm "$FH/.claude-team/rules-lite.md"
out=$(env HOME="$FH" bash "$SCAN" "$REPO" 2>&1)
printf '%s' "$out" | grep -qF -- "건너뜀 — 읽을 수 없음: $FH/.claude-team/rules-lite.md"; ok $? "좌석 규약 부재 — 건너뜀 출력"
[ "$(sec "$out" '[1순위')" = 'fb-in-seat.md fb-in.md fb-p1.md fb-z.dot.md' ]; ok $? "좌석 규약 부재 — 1순위 = fb-in-seat.md fb-in.md fb-p1.md fb-z.dot.md (실제: $(sec "$out" '[1순위'))"

echo "Tests run: $run, passed: $passed, failed: $((run - passed))"
[ "$run" -gt 0 ] && [ "$passed" -eq "$run" ]
