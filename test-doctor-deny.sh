#!/usr/bin/env bash
# doctor.sh [5g] 전역 deny 대조 · [5i] 확인(ask) 규칙 대조 시험 — 가짜 킷(doctor.sh 사본 + 가짜 템플릿·등록 파일)과 가짜 HOME 으로
# doctor 를 돌려 그 구간만 본다. 실제 ~/.claude·킷 등록 파일은 읽지 않는다. 기대 문자열은 리터럴.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/doctor-deny.XXXXXX") || exit 1
trap 'case "$ROOT" in */doctor-deny.*) rm -rf "$ROOT" ;; esac' EXIT
T=0; P=0; F=0
OUT="$ROOT/out"

# $1 = 케이스 이름, $2 = 라이브 settings.json 내용(없으면 '-' → 파일 안 만듦), $3 = 템플릿 내용, $4 = 등록 파일 내용 → $OUT 에 [5g] 구간
run5g() {
  local c="$ROOT/$1" k h
  k="$c/kit"; h="$c/home"; mkdir -p "$k/global" "$h/.claude"
  cp "$HERE/doctor.sh" "$k/doctor.sh"
  printf '%s\n' "$3" > "$k/global/settings.json.template"
  printf '%s\n' "$4" > "$k/settings-deny-kit-only.txt"
  [ "$2" = - ] || printf '%s\n' "$2" > "$h/.claude/settings.json"
  HOME="$h" SCRUB_NAMES_FILE="$c/none" bash "$k/doctor.sh" 2>&1 | sed -n '/=== \[5g\]/,/=== \[5h\]/p' | sed '1d;$d' > "$OUT"
}
has()  { T=$((T+1)); if grep -qF -- "$2" "$OUT"; then P=$((P+1)); else F=$((F+1)); printf 'FAIL %s (기대 [%s] 없음)\n' "$1" "$2"; sed 's/^/    | /' "$OUT"; fi; }
hasnt(){ T=$((T+1)); if grep -qF -- "$2" "$OUT"; then F=$((F+1)); printf 'FAIL %s ([%s] 있으면 안 됨)\n' "$1" "$2"; sed 's/^/    | /' "$OUT"; else P=$((P+1)); fi; }

TM='{"permissions":{"deny":["Bash(a)","Bash(b)","Bash(c)"]}}'
REG='# 주석
Bash(c)
'
# ⓓ 정합 — 라이브 ⊂ 템플릿, 차이 = 등록 그대로
run5g d '{"permissions":{"deny":["Bash(a)","Bash(b)"]}}' "$TM" "$REG"
has "ⓓ 정합 ok" "✓ 전역 deny 정합(라이브 2 · 템플릿 3 · 등록된 의도 차이 1)"; hasnt "ⓓ 경고 없음" "⚠"
# ⓐ 라이브에만 — 홈 절대경로는 ~ 로
run5g a "{\"permissions\":{\"deny\":[\"Bash(a)\",\"Bash(b)\",\"Read($ROOT/a/home/.ssh/**)\"]}}" "$TM" "$REG"
has "ⓐ 라이브에만 경고" "⚠ deny 라이브에만: [Read(~/.ssh/**)]"; hasnt "ⓐ 홈 절대경로 미출력" "$ROOT/a/home"
# ⓑ 템플릿에만 + 미등록
run5g b '{"permissions":{"deny":["Bash(a)"]}}' "$TM" "$REG"
has "ⓑ 미등록 경고" "⚠ deny 템플릿에만(의도 차이 미등록): [Bash(b)]"
# ⓒ 등록돼 있는데 템플릿에 없음 = 경고 / 등록 항목이 라이브에도 있음 = ✓ 정보(경고 아님)
run5g c '{"permissions":{"deny":["Bash(a)","Bash(b)","Bash(c)"]}}' "$TM" "$REG
Bash(zz)"
has "ⓒ 등록 낡음(템플릿에 없음)" "⚠ deny 등록이 낡음(템플릿에 없음): [Bash(zz)]"
has "ⓒ 등록 항목이 라이브에 = 정보 줄" "✓ 등록된 의도 차이 중 이 머신 라이브에 있는 것: [Bash(c)] — 킷 기본값 그대로(새 머신이면 정상)"
hasnt "ⓒ 라이브에 있음은 경고 아님" "(라이브에 있음)"
# 등록·라이브에 있으나 템플릿에서 빠진 규칙 — ✓ 정보 줄(킷 기본값 그대로)에 넣지 않는다
run5g x '{"permissions":{"deny":["Bash(a)","Bash(X)"]}}' '{"permissions":{"deny":["Bash(a)"]}}' 'Bash(X)'
hasnt "템플릿 밖 등록 항목은 정보 줄 아님" "✓ 등록된 의도 차이 중"
has "템플릿 밖: 라이브에만 경고" "⚠ deny 라이브에만: [Bash(X)]"
has "템플릿 밖: 등록 낡음 경고" "⚠ deny 등록이 낡음(템플릿에 없음): [Bash(X)]"
# 새 머신 — 라이브 = 템플릿 전체(등록 항목 전부 라이브에 있음) → 경고 없이 정보 줄 + 정합
run5g nm '{"permissions":{"deny":["Bash(a)","Bash(b)","Bash(c)"]}}' "$TM" "$REG"
hasnt "새 머신 경고 없음" "⚠"
has "새 머신 정보 줄" "✓ 등록된 의도 차이 중 이 머신 라이브에 있는 것: [Bash(c)]"
has "새 머신 정합" "✓ 전역 deny 정합(라이브 3 · 템플릿 3 · 등록된 의도 차이 1)"
# 판정 불가 — 라이브 없음 · deny 배열 아님 · permissions 없음 · JSON 깨짐 · 문자열 아닌 원소
run5g n1 - "$TM" "$REG"; has "불가: 라이브 없음" "⚠ 라이브 settings.json 없음 — 전역 deny 대조 판정 불가"
for x in 'n2|{"permissions":{"deny":"Bash(a)"}}' 'n3|{"theme":"dark"}' 'n4|{"permissions":' 'n5|{"permissions":{"deny":["Bash(a)",3]}}'; do
  run5g "${x%%|*}" "${x#*|}" "$TM" "$REG"
  has "불가: ${x%%|*}" "못 읽음(키 없음·형식·JSON) — 전역 deny 대조 판정 불가"; hasnt "불가 ${x%%|*}: ok 아님" "✓"
done
# 읽기 전용 — doctor 실행 전후 라이브 settings.json 불변
L="$ROOT/d/home/.claude/settings.json"; s0=$(cksum < "$L")
HOME="$ROOT/d/home" SCRUB_NAMES_FILE="$ROOT/none" bash "$ROOT/d/kit/doctor.sh" >/dev/null 2>&1
T=$((T+1)); if [ "$(cksum < "$L")" = "$s0" ]; then P=$((P+1)); else F=$((F+1)); echo "FAIL 라이브 settings.json 이 바뀜"; fi

# --- [5i] 확인(ask) 규칙 대조 ---
# $1 = 케이스 이름, $2 = 라이브 settings.json 내용(- = 파일 없음), $3 = 템플릿 내용 → $OUT 에 [5i] 구간 · 전체 출력 = $ROOT/i-<케이스>/all
run5i() {
  local c="$ROOT/i-$1" k h
  k="$c/kit"; h="$c/home"; mkdir -p "$k/global" "$h/.claude"
  cp "$HERE/doctor.sh" "$k/doctor.sh"
  printf '%s\n' "$3" > "$k/global/settings.json.template"
  [ "$2" = - ] || printf '%s\n' "$2" > "$h/.claude/settings.json"
  HOME="$h" SCRUB_NAMES_FILE="$c/none" bash "$k/doctor.sh" > "$c/all" 2>&1
  sed -n '/=== \[5i\]/,/=== \[6\]/p' "$c/all" | sed '1d;$d' > "$OUT"
}
TA='{"permissions":{"ask":["Bash(a *)","Bash(b *)","Edit(~/.claude/settings.json)"]}}'
MK='mcp__example-zz-db__liveonly'   # 라이브에만 있는 ask 규칙 표지 — 값이 doctor 출력 어디에도 나오면 안 된다
# 빠진 것 경고(템플릿 값) · allow 에 둔 것 = 사용자 결정 정보 줄 · 라이브에만 = 값 미출력
run5i m "{\"permissions\":{\"allow\":[\"Edit(~/.claude/settings.json)\"],\"ask\":[\"Bash(a *)\",\"$MK\"],\"deny\":[]}}" "$TA"
has   "ⓜ 템플릿에만 = 경고(템플릿 값)" "⚠ 확인(ask) 규칙이 이 머신에 없음(템플릿에만): [Bash(b *)] — 라이브 settings.json 의 permissions.ask 에 넣는다(라이브 편집 = 킷 scripts/live-edit.sh begin → 사본 편집 → commit)"
has   "ⓜ allow 에 둔 템플릿 규칙 = 정보 줄" "✓ 템플릿 확인(ask) 규칙 중 라이브 allow·deny 에 둔 것(사용자 결정 — 경고 안 함): [Edit(~/.claude/settings.json)]"
hasnt "ⓜ 라이브 ask 에 있는 규칙 = 언급 없음" "[Bash(a *)]"
hasnt "ⓜ 빠진 것이 있으면 정합 줄 없음" "✓ 확인(ask) 규칙 정합"
hasnt "ⓜ bootstrap 재실행 안내 없음" "bootstrap-machine.sh 재실행"
T=$((T+1)); if grep -qF -- "$MK" "$ROOT/i-m/all"; then F=$((F+1)); echo "FAIL ⓜ 라이브에만 있는 ask 규칙 값이 doctor 출력에 나옴"; else P=$((P+1)); fi
# deny 에 둔 것도 사용자 결정 · 정합 줄의 건수(라이브에만 = 값 없이 건수)
run5i k "{\"permissions\":{\"ask\":[\"Bash(a *)\",\"Edit(~/.claude/settings.json)\",\"$MK\",\"$MK\"],\"deny\":[\"Bash(b *)\"]}}" "$TA"
has   "ⓚ 정합 줄 = 템플릿·라이브 ask·라이브에만 건수" "✓ 확인(ask) 규칙 정합(템플릿 3건 모두 라이브 allow·ask·deny 에 있음 · 라이브 ask 3건 중 템플릿 밖 1건 — 대조 대상 밖, 값 미출력)"
has   "ⓚ deny 에 둔 템플릿 규칙 = 정보 줄" "에 둔 것(사용자 결정 — 경고 안 함): [Bash(b *)]"
hasnt "ⓚ 경고 없음" "⚠"
T=$((T+1)); if grep -qF -- "$MK" "$ROOT/i-k/all"; then F=$((F+1)); echo "FAIL ⓚ 라이브에만 있는 ask 규칙 값이 doctor 출력에 나옴"; else P=$((P+1)); fi
# permissions 가 없는 라이브 = 템플릿 규칙 전부 빠짐
run5i z '{"theme":"dark"}' "$TA"
has   "ⓩ permissions 없음 = 전부 경고" "⚠ 확인(ask) 규칙이 이 머신에 없음(템플릿에만): [Bash(a *)] [Bash(b *)] [Edit(~/.claude/settings.json)]"
# 템플릿에 ask 없음 = 대조 대상 없음
run5i e '{"permissions":{"ask":["Bash(a *)"]}}' '{"permissions":{"deny":["Bash(x)"]}}'
has   "ⓔ 템플릿 ask 없음 = 대상 없음" "✓ 킷 템플릿에 확인(ask) 규칙 없음 — 대조 대상 없음"
# 판정 불가 — 라이브 없음 · 라이브 형식(permissions 가 객체 아님 · ask·allow·deny 가 문자열 배열 아님 · JSON 깨짐 · 최상위 배열 · JSON 값 2개) · 템플릿 형식
run5i n1 - "$TA"; has "불가: 라이브 없음" "⚠ 라이브 settings.json 없음 — 확인(ask) 규칙 대조 판정 불가"
for x in 'p|{"permissions":"x"}' 'a|{"permissions":{"ask":"Bash(a *)"}}' 'w|{"permissions":{"allow":[1]}}' 'd|{"permissions":{"deny":{}}}' 'j|{"permissions":' 'r|[]' 'v|{} {}'; do
  run5i "n${x%%|*}" "${x#*|}" "$TA"
  has   "불가: 라이브 ${x%%|*}" "⚠ 라이브 settings.json 의 permissions 를 못 읽음(JSON 깨짐·최상위나 permissions 가 객체가 아님·allow·ask·deny 가 문자열 배열이 아님) — 확인(ask) 규칙 대조 판정 불가"
  hasnt "불가 라이브 ${x%%|*}: ✓ 없음" "✓"
done
for x in 'ta|{"permissions":{"ask":"x"}}' 'tj|{"permissions":'; do
  run5i "${x%%|*}" '{"permissions":{"ask":["Bash(a *)"]}}' "${x#*|}"
  has   "불가: 템플릿 ${x%%|*}" "⚠ 킷 템플릿(global/settings.json.template)의 permissions 를 못 읽음(없음·JSON 깨짐·형식) — 확인(ask) 규칙 대조 판정 불가"
  hasnt "불가 템플릿 ${x%%|*}: ✓ 없음" "✓"
done
# 실제 킷 템플릿 — 새 머신 상태(라이브 = 템플릿)면 [5i] 경고 0
run5i real "$(cat "$HERE/global/settings.json.template")" "$(cat "$HERE/global/settings.json.template")"
has   "실제 템플릿 그대로 = 정합" "✓ 확인(ask) 규칙 정합(템플릿 "
hasnt "실제 템플릿 그대로 = 경고 없음" "⚠"
# 읽기 전용 — 대조가 끝까지 도는 케이스에서도 라이브 settings.json 불변
L="$ROOT/i-m/home/.claude/settings.json"; s0=$(cksum < "$L")
HOME="$ROOT/i-m/home" SCRUB_NAMES_FILE="$ROOT/none" bash "$ROOT/i-m/kit/doctor.sh" >/dev/null 2>&1
T=$((T+1)); if [ "$(cksum < "$L")" = "$s0" ]; then P=$((P+1)); else F=$((F+1)); echo "FAIL [5i] 케이스 라이브 settings.json 이 바뀜"; fi

echo "Tests run: $T, passed: $P, failed: $F"
[ "$T" -gt 0 ] && [ "$F" = 0 ]
