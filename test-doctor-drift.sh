#!/usr/bin/env bash
# doctor.sh [5] 경로 드리프트의 백업 제외·[5c] 내용 드리프트의 지문 등록 시험 — 가짜 킷(doctor.sh 사본 + global/skills 한 파일
# + kit-drift-exclude.txt)과 가짜 HOME 으로 doctor 를 돌려 해당 구간만 본다. 실제 ~/.claude·킷 등록 파일은 읽지 않는다.
# 기대 해시는 픽스처 내용의 md5 리터럴(doctor 와 같은 계산으로 만들지 않는다).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/doctor-drift.XXXXXX") || exit 1
trap 'case "$ROOT" in */doctor-drift.*) rm -rf "$ROOT" ;; esac' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
T=0; P=0; F=0
OUT="$ROOT/out"
KH=78369b695625a45225a974afbde62867   # md5("kit __X__\n")
LH=c1b1e0f466770e8c5de3473d196d046a   # md5("kit REAL\n")

# $1 = 케이스 이름, $2 = 구간(5|5c), $3 = 킷 파일 내용, $4 = 라이브 파일 내용, $5 = kit-drift-exclude.txt 내용, $6 = 라이브 hooks 에 둘 파일 이름(없으면 빈 값), $7 = 그 내용
run() {
  local c="$ROOT/$1" k h
  k="$c/kit"; h="$c/home"; mkdir -p "$k/global/skills/s" "$h/.claude/skills/s" "$h/.claude/hooks"
  cp "$HERE/doctor.sh" "$k/doctor.sh"
  printf '%s\n' "$3" > "$k/global/skills/s/a.txt"; printf '%s\n' "$4" > "$h/.claude/skills/s/a.txt"
  printf '%s\n' "$5" > "$k/kit-drift-exclude.txt"
  [ -n "$6" ] && printf '%s\n' "$7" > "$h/.claude/hooks/$6"
  case "$2" in
    5)  HOME="$h" SCRUB_NAMES_FILE="$c/none" bash "$k/doctor.sh" 2>&1 | sed -n '/=== \[5\]/,/=== \[5b\]/p' | sed '1d;$d' > "$OUT" ;;
    5c) HOME="$h" SCRUB_NAMES_FILE="$c/none" bash "$k/doctor.sh" 2>&1 | sed -n '/=== \[5c\]/,/=== \[5d\]/p' | sed '1d;$d' > "$OUT" ;;
  esac
}
has()  { T=$((T+1)); if grep -qF -- "$2" "$OUT"; then P=$((P+1)); else F=$((F+1)); printf 'FAIL %s (기대 [%s] 없음)\n' "$1" "$2"; sed 's/^/    | /' "$OUT"; fi; }
hasnt(){ T=$((T+1)); if grep -qF -- "$2" "$OUT"; then F=$((F+1)); printf 'FAIL %s ([%s] 있으면 안 됨)\n' "$1" "$2"; sed 's/^/    | /' "$OUT"; else P=$((P+1)); fi; }

# [5] — 시험 백업(*.test.sh.bak-*)의 남의 홈 경로는 드리프트가 아니고, 일반 훅의 남의 홈 경로는 여전히 드리프트다.
run p1 5 'kit' 'kit' '' 'x.test.sh.bak-20261201' 'cd /Users/otheruser/x'
has   "P1 시험 백업 속 남의 홈 → 정합" "✓ 홈 경로 정합"
hasnt "P1 시험 백업 속 경로 미출력" "/Users/otheruser"
run p2 5 'kit' 'kit' '' 'x.sh' 'cd /Users/otheruser/x'
has   "P2 일반 훅 속 남의 홈 → 경고" "현재 홈"
has   "P2 경고에 그 경로" "/Users/otheruser"

# [5c] — 지문 등록
run c1 5c 'kit __X__' 'kit REAL' '# 비어 있음' '' ''
has   "C1 미등록 차이 → 드리프트" "드리프트(수동 판정·동기 필요): skills/s/a.txt"
has   "C1 지문 후보 줄 출력" "content/skills/s/a.txt $KH $LH"
T=$((T+1)); if grep -qxF "content/skills/s/a.txt $KH $LH" "$OUT"; then P=$((P+1)); else F=$((F+1)); echo "FAIL C1b 지문 후보 줄이 등록 형식 그대로(들여쓰기 없음)가 아님"; fi
run c2 5c 'kit __X__' 'kit REAL' "content/skills/s/a.txt $KH $LH" '' ''
has   "C2 등록 지문 일치 → 드리프트 없음" "✓ 내용 드리프트 없음"
run c3 5c 'kit __X__' 'kit REAL2' "content/skills/s/a.txt $KH $LH" '' ''
has   "C3 라이브가 바뀌면 다시 드리프트" "드리프트(수동 판정·동기 필요): skills/s/a.txt"
run c4 5c 'kit __Y__' 'kit REAL' "content/skills/s/a.txt $KH $LH" '' ''
has   "C4 킷이 바뀌면 다시 드리프트" "드리프트(수동 판정·동기 필요): skills/s/a.txt"
run c5 5c 'kit __X__' 'kit REAL' "content/skills/s/a.txt $KH $LH # 사유" '' ''
has   "C5 형식 어긋난 줄(뒤에 덧붙임)은 불인정" "드리프트(수동 판정·동기 필요): skills/s/a.txt"
run c6 5c 'kit __X__' 'kit REAL' "content/skills/s/b.txt $KH $LH" '' ''
has   "C6 다른 경로의 지문은 불인정" "드리프트(수동 판정·동기 필요): skills/s/a.txt"
run c7 5c 'kit same' 'kit same' '' '' ''
has   "C7 같은 내용 → 드리프트 없음" "✓ 내용 드리프트 없음"
hasnt "C7 지문 안내 없음" "지문 줄"

echo "Tests run: $T, passed: $P, failed: $F"
[ "$T" -gt 0 ] && [ "$F" = 0 ]
