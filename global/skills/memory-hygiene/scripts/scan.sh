#!/usr/bin/env bash
# memory-hygiene 스캔 — 현재 프로젝트 memory의 위생 후보를 리포트(판단·수정은 하지 않음).
# 사용: bash scan.sh [프로젝트경로]   (생략 시 $CLAUDE_PROJECT_DIR → $PWD)
set -u

proj="${1:-${CLAUDE_PROJECT_DIR:-$PWD}}"
slug=$(printf '%s' "$proj" | sed 's#/#-#g')
MEM="$HOME/.claude/projects/$slug/memory"
IDX="$MEM/MEMORY.md"

# cwd 가 이미 memory 디렉터리면 슬러그를 다시 씌우지 않는다 — 씌우면 존재하지 않는 경로가 되어
# "memory 없음"으로 즉시 종료하고, 그 미실행이 호출자에게는 "위생 문제 0건"으로 보인다
# (2026-09-09 실측: 그 1줄 출력을 탐지력 손실로 오독해 스크립트를 의심했다).
if [ ! -f "$IDX" ] && [ -f "$proj/MEMORY.md" ]; then
  MEM="$proj"
  IDX="$MEM/MEMORY.md"
fi

if [ ! -f "$IDX" ]; then
  echo "✗ memory 없음: $MEM (프로젝트 경로 확인: $proj)"; exit 1
fi

echo "=== memory-hygiene 스캔: $MEM ==="
total=$(ls "$MEM"/*.md 2>/dev/null | grep -cv 'MEMORY\.md')
echo "파일 ${total}개 · 인덱스 $(grep -c '^- \[' "$IDX" 2>/dev/null)라인"

echo
echo "--- [1] 인덱스 죽은 링크(파일 부재) ---"
found=0
grep -oE '\]\([^)]+\.md\)' "$IDX" | sed 's/^](//;s/)$//' | sort -u | while IFS= read -r f; do
  case "$f" in /*) p="$f";; *) p="$MEM/$f";; esac
  [ -f "$p" ] || { echo "  ✗ $f"; }
done
echo "  (출력 없으면 정상)"

echo
echo "--- [2] 본문 죽은 [[위키링크]] (미래 마킹 의도일 수 있음 — 판단 대상) ---"
# 링크 대상은 프로젝트 memory 만이 아니다 — 전역 규약이 조항 근거를 rules-rationale 로 빼면서
# `[[슬러그]]` 가 그쪽 파일을 가리킨다(전역 CLAUDE.md 머리말: "정본 = ~/.claude/rules-rationale/<이름>.md").
# 그 디렉터리를 보지 않으면 정상 포인터가 죽은 링크로 무더기 오탐되고(2026-09-09 실측 37건 중 실제 0건),
# 목록이 무용해져 다음 사람이 [2] 절을 통째로 건너뛴다.
RATIONALE="${CLAUDE_RULES_RATIONALE:-$HOME/.claude/rules-rationale}"
for f in "$MEM"/*.md; do
  [ "$(basename "$f")" = "MEMORY.md" ] && continue
  # 유효 위키링크는 슬러그 형식만 — 코드 스니펫의 [[ ]] 리터럴(Thymeleaf 등) 오탐 제외.
  grep -oE '\[\[[^]|]+\]\]' "$f" 2>/dev/null | sed 's/^\[\[//;s/\]\]$//' | grep -E '^[A-Za-z0-9._-]+$' | sort -u | while IFS= read -r l; do
    [ -f "$MEM/$l.md" ] && continue
    [ -f "$RATIONALE/$l.md" ] && continue
    echo "  ? $(basename "$f"): [[$l]]"
  done
done
echo "  (출력 없으면 정상)"

echo
echo "--- [3] 진행표시 마커 잔존(완료됐다면 3곳 동기 치환 대상) ---"
MARK='🔴|🟡|⛔|미검증|검증중|미커밋|커밋 대기|보류|재개 시|잔여|pending|대기$'
echo "  [인덱스]"
idx_hits=$(grep -nE "$MARK" "$IDX")
if [ -n "$idx_hits" ]; then printf '%s\n' "$idx_hits" | sed 's/^/    /'; else echo "    (없음)"; fi
echo "  [파일 description]"
for f in "$MEM"/*.md; do
  [ "$(basename "$f")" = "MEMORY.md" ] && continue
  sed -n '1,10p' "$f" | grep -E '^description:' | grep -qE "$MARK" && echo "    $(basename "$f")"
done
echo "  [본문(파일당 건수)]"
for f in "$MEM"/*.md; do
  [ "$(basename "$f")" = "MEMORY.md" ] && continue
  n=$(sed -n '11,$p' "$f" | grep -cE "$MARK")
  [ "$n" -gt 0 ] && echo "    $(basename "$f"): ${n}건"
done

echo
echo "--- [4] pending·next-* 파일(완료 시 은퇴 대상) ---"
pending_files=$(ls "$MEM"/next-*.md "$MEM"/*-pending*.md 2>/dev/null)
if [ -n "$pending_files" ]; then printf '%s\n' "$pending_files" | sed 's/^/  /'; else echo "  (없음)"; fi

echo
echo "--- [5] 인덱스 비대 라인(>200자 — 훅 초과 여부 판단 대상) ---"
awk 'length > 200 && /^- \[/ {printf "  %d자: %.80s...\n", length, $0}' "$IDX"
echo
echo "--- [6] memory 에만 사는 강제 규칙(승격 후보 — feedback 유형 · 파일명만) ---"
# 유형 = frontmatter 의 metadata: 아래 들여쓴 type:(최상위 type: 가 아니다). 본문 = frontmatter 닫는 --- 뒤.
#   A = 본문에 절대 표지 · B = 슬러그(파일명 - .md)가 아래 규약 파일 어디에도 없음 · C = 본문에 집행 장치 언급 없음.
ABS='항상|반드시|절대|금지|하지 않는다|하지 마|말 것|필수'
ENF='\.sh|pre-push|pre-commit|훅|가드|게이트'
mem_type() { awk 'NR==1 { if ($0 != "---") exit; next }
  $0 == "---" { exit }
  /^metadata:[[:space:]]*$/ { m = 1; next }
  m && /^[^[:space:]]/ { m = 0 }
  m && /^[[:space:]]+type:/ { sub(/^[[:space:]]+type:[[:space:]]*/, ""); gsub(/["'"'"'[:space:]]/, ""); print; exit }' "$1"; }
mem_body() { awk 'NR==1 { if ($0 != "---") { b = 1; print; next } fm = 1; next }
  fm && $0 == "---" { fm = 0; b = 1; next }
  b { print }' "$1"; }
rule_files=""
for rf in "$HOME/.claude/CLAUDE.md" "$proj/CLAUDE.md" "$HOME/.claude-team/rules-lite.md"; do
  if [ -f "$rf" ]; then rule_files="$rule_files
$rf"; else echo "  (조건 B 대조에서 건너뜀 — 읽을 수 없음: $rf)"; fi
done
p1=""; p2=""; noidx=""
for f in "$MEM"/*.md; do
  bn=$(basename "$f"); [ "$bn" = "MEMORY.md" ] && continue
  [ "$(mem_type "$f")" = feedback ] || continue
  grep -qF -- "]($bn)" "$IDX" 2>/dev/null || noidx="$noidx
    $bn"
  body=$(mem_body "$f")
  printf '%s' "$body" | grep -qE -- "$ABS" || continue                     # A
  slug=${bn%.md}; inrules=0
  slug_re=$(printf '%s' "$slug" | sed 's/[][(){}.*+?^$|\]/\\&/g')              # 슬러그는 글자 그대로 찾는다(정규식 특수문자 이스케이프)
  while IFS= read -r rf; do
    [ -n "$rf" ] || continue
    grep -qE -- "(^|[^A-Za-z0-9_-])${slug_re}([^A-Za-z0-9_-]|\$)" "$rf" 2>/dev/null && { inrules=1; break; }   # 이름 전체가 맞을 때만(다른 이름의 일부는 제외)
  done <<EOF_RULES
$rule_files
EOF_RULES
  [ "$inrules" = 0 ] || continue                                             # B
  if printf '%s' "$body" | grep -qE -- "$ENF"; then p2="$p2
    $bn"; else p1="$p1
    $bn"; fi                                                                 # C
done
echo "  [1순위 — 절대 표지 · 규약에 없음 · 집행 장치 언급 없음]"
if [ -n "$p1" ]; then printf '%s\n' "${p1#?}"; else echo "    (없음)"; fi
echo "  [2순위 — 절대 표지 · 규약에 없음 · 집행 장치 언급 있음(훅이 받치는지 확인만)]"
if [ -n "$p2" ]; then printf '%s\n' "${p2#?}"; else echo "    (없음)"; fi
echo "  [MEMORY.md 색인에 없는 feedback 파일]"
if [ -n "$noidx" ]; then printf '%s\n' "${noidx#?}"; else echo "    (없음)"; fi
echo
echo "=== 스캔 끝 — 처분은 SKILL.md §2 판단 기준으로 ==="
