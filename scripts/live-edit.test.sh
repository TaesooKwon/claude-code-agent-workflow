#!/usr/bin/env bash
# scripts/live-edit.sh 시험 — mktemp -d 의 /tmp 아래 가짜 파일만 쓴다(TMPDIR 도 그 안으로 바꿔 상태 디렉터리까지 가둔다).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
LE="$HERE/live-edit.sh"
ROOT=$(mktemp -d /tmp/live-edit-test.XXXXXX) || exit 1
trap 'case "$ROOT" in /tmp/live-edit-test.*) rm -rf "$ROOT" ;; esac' EXIT
export TMPDIR="$ROOT/tmp"; mkdir -p "$TMPDIR"
BASE="$TMPDIR/live-edit-$(id -u)"
OUT="$ROOT/out"
unset CLAUDE_CODE_SESSION_ID LIVE_EDIT_FORCE   # owner 비교가 이 시험을 돌리는 세션 값에 끌리지 않게
export HOME="$ROOT/home0"; mkdir -p "$HOME"; unset CLAUDE_CONFIG_DIR   # begin 의 읽기 제한 대조가 실제 settings 를 읽지 않게(이 가짜 HOME 엔 settings 없음 = 규칙 없음)

T=0; P=0; F=0
pass() { T=$((T+1)); P=$((P+1)); }
fail() { T=$((T+1)); F=$((F+1)); printf 'FAIL %s\n' "$1"; [ -f "$OUT" ] && sed 's/^/    | /' "$OUT"; }
check() { local name=$1; shift; if "$@"; then pass; else fail "$name"; fi; }
le() { bash "$LE" "$@"; }
nbak() { find "$(dirname "$1")" -maxdepth 1 -name "$(basename "$1").bak-le-*" | wc -l | tr -d ' '; }
nstate() { find "$BASE" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l | tr -d ' '; }
mkf() { mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" > "$1"; }
# 시험용 stat 스텁 — PATH 맨 앞에 두면 -f "$STUB_FMT" 를 "$STUB_PFX" 로 시작하는 경로에 물을 때 "$STUB_VAL" 을, 나머지는 진짜 stat 에 넘긴다.
STUB="$ROOT/stub"; mkdir -p "$STUB"
cat > "$STUB/stat" <<'EOF'
#!/bin/bash
if [ "$#" = 3 ] && [ "$1" = -f ] && [ "$2" = "${STUB_FMT-}" ]; then
  case $3 in "${STUB_PFX-}"*) printf '%s\n' "$STUB_VAL"; exit 0 ;; esac
fi
exec /usr/bin/stat "$@"
EOF
chmod 755 "$STUB/stat"
# 시험용 ln 스텁 — LN_HOLD 가 있으면 "$LN_HOLD.in" 을 만들고 "$LN_HOLD.go" 가 생길 때까지(0.05초 간격 200회까지) 기다린 뒤 진짜 ln 을 부르고 "$LN_HOLD.done" 을 만든다.
#   LN_PLANT 가 있으면 진짜 ln 전에 마지막 인자 이름에 그 내용을 써 둔다(이름 검사와 ln 사이의 선점 흉내).
cat > "$STUB/ln" <<'EOF'
#!/bin/bash
if [ -n "${LN_HOLD-}" ]; then
  : > "$LN_HOLD.in"; i=0
  while [ ! -e "$LN_HOLD.go" ] && [ "$i" -lt 200 ]; do sleep 0.05; i=$((i+1)); done
fi
if [ -n "${LN_PLANT-}" ]; then for a; do last=$a; done; printf '%s\n' "$LN_PLANT" > "$last"; fi
/bin/ln "$@"; r=$?
[ -n "${LN_HOLD-}" ] && : > "$LN_HOLD.done"
exit "$r"
EOF
chmod 755 "$STUB/ln"
# 시험용 mkdir 스텁 — MKDIR_HOLD 가 있고 마지막 인자가 */commit.lock 이면 "$MKDIR_HOLD.in" 을 만들고 "$MKDIR_HOLD.go" 를 기다린 뒤(0.05초 간격 200회까지) 진짜 mkdir 을 부른다.
cat > "$STUB/mkdir" <<'EOF'
#!/bin/bash
for a; do last=$a; done
if [ -n "${MKDIR_HOLD-}" ]; then
  case ${last-} in */commit.lock)
    : > "$MKDIR_HOLD.in"; i=0
    while [ ! -e "$MKDIR_HOLD.go" ] && [ "$i" -lt 200 ]; do sleep 0.05; i=$((i+1)); done ;;
  esac
fi
exec /bin/mkdir "$@"
EOF
chmod 755 "$STUB/mkdir"
waitfor() { local i=0; while [ ! -e "$1" ] && [ "$i" -lt 200 ]; do sleep 0.05; i=$((i+1)); done; }
# 거부 안내의 명령 3줄(cp -p → abort → begin)을 출력 순서대로 그대로 실행 → KEEP(보존 경로)·NEWW(새 begin 의 사본 경로). 줄이 빠지거나 실패하면 1.
follow_keep() {
  local c1 c2 c3
  c1=$(sed -n 's/^  \(cp -p .*\)$/\1/p' "$OUT"); c2=$(sed -n 's/^  \(bash .* abort .*\)$/\1/p' "$OUT"); c3=$(sed -n 's/^  \(bash .* begin .*\)$/\1/p' "$OUT")
  { [ -n "$c1" ] && [ -n "$c2" ] && [ -n "$c3" ]; } || return 1
  KEEP=; eval "set -- $c1" 2>/dev/null && KEEP=${4-}
  [ -n "$KEEP" ] && eval "$c1" && eval "$c2" >/dev/null 2>&1 && NEWW=$(eval "$c3" 2>/dev/null)
}

# 1 정상 교체 — 내용 교체·백업에 옛 내용·상태 정리·결과 한 줄
f="$ROOT/d1/a.txt"; mkf "$f" old
w=$(le begin "$f" 2>"$OUT"); check "1 begin 이 사본 경로 출력" [ -f "$w" ]
check "1 상태 디렉터리 700" [ "$(stat -f %Lp "$BASE")" = 700 ]
printf 'new\n' > "$w"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "1 commit rc 0" [ "$rc" = 0 ]
check "1 원본이 새 내용" [ "$(cat "$f")" = new ]
check "1 백업 1개·옛 내용" [ "$(nbak "$f")" = 1 ]; check "1 백업 내용" [ "$(cat "$f".bak-le-*)" = old ]
check "1 결과 한 줄" grep -q '^live-edit: 교체함 ' "$OUT"
check "1 상태 정리" [ "$(nstate)" = 0 ]

# 2 심링크 경로 입력 — 실파일 교체, 링크 보존, 백업은 실파일 옆
d="$ROOT/d2"; mkf "$d/real.conf" old; ln -s real.conf "$d/link.conf"
w=$(le begin "$d/link.conf" 2>"$OUT"); printf 'new\n' > "$w"
le commit "$d/link.conf" >"$OUT" 2>&1; rc=$?
check "2 commit rc 0" [ "$rc" = 0 ]
check "2 실파일 교체" [ "$(cat "$d/real.conf")" = new ]
check "2 링크 보존" [ -L "$d/link.conf" ]; check "2 링크 대상 불변" [ "$(readlink "$d/link.conf")" = real.conf ]
check "2 백업은 실파일 옆" [ "$(nbak "$d/real.conf")" = 1 ]; check "2 링크 이름 백업 없음" [ "$(nbak "$d/link.conf")" = 0 ]

# 3 중간 변경 감지 — commit 거부, 원본 불변(다른 쪽 내용 유지), 백업 남지 않음, 사본 남김, 잠금 풀림
#   차이는 상태 디렉터리의 changed.diff(600)에만 — stderr 엔 경로·바뀐 줄 수만(라이브 내용 줄 0). 안내된 명령을 그대로 따르면 편집이 보존 사본에 남는다.
f="$ROOT/d3/b.txt"; mkf "$f" OLD-LINE-3
w=$(le begin "$f" 2>"$OUT"); SD3=$(dirname "$w"); printf 'mine\n' > "$w"
printf 'THEIRS-SECRET-3\n' > "$f"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "3 commit 거부 rc 1" [ "$rc" = 1 ]
check "3 원본 불변" [ "$(cat "$f")" = THEIRS-SECRET-3 ]
check "3 거부 사유" grep -q 'begin 이후 원본 내용이 바뀜' "$OUT"
check "3 백업 남지 않음" [ "$(nbak "$f")" = 0 ]
check "3 사본 남김" [ "$(cat "$w")" = mine ]
check "3 잠금 풀림" [ ! -e "$SD3/commit.lock" ]
check "3 stderr 에 지금 원본 내용 줄 0" [ "$(grep -c 'THEIRS-SECRET-3' "$OUT")" = 0 ]
check "3 stderr 에 begin 때 원본 내용 줄 0" [ "$(grep -c 'OLD-LINE-3' "$OUT")" = 0 ]
check "3 stderr 에 차이 파일 경로·바뀐 줄 수" grep -qF "바뀐 줄 2 · 내용은 파일에만(권한 600 · abort 가 상태와 함께 지운다): $SD3/changed.diff" "$OUT"
check "3 차이 파일의 지운 줄" grep -qx -- '-OLD-LINE-3' "$SD3/changed.diff"; check "3 차이 파일의 더한 줄" grep -qx -- '+THEIRS-SECRET-3' "$SD3/changed.diff"
check "3 차이 파일 권한 600" [ "$(stat -f %Lp "$SD3/changed.diff")" = 600 ]
check "3 복구 순서 안내" grep -q '사본을 보존 경로로 cp 한 뒤 abort → begin → 새 사본에 변경 재적용' "$OUT"
check "3 안내된 cp → abort → begin 이 그대로 실행됨" follow_keep
check "3 따른 뒤 보존 사본에 내 편집" [ "$(cat "$KEEP")" = mine ]
check "3 따른 뒤 새 사본 = 지금 원본" [ "$(cat "$NEWW")" = THEIRS-SECRET-3 ]
le abort "$f" >/dev/null 2>&1; rm -f "$KEEP"

# 3k 한글·특수문자(' $ 공백) 경로 — 안내 명령이 UTF-8 그대로의 작은따옴표 인용(리터럴)이고, 그대로 따라도 확장 없이 동작한다
RR=$(cd "$ROOT" && pwd -P); LER=$(realpath -- "$LE")
f="$ROOT/한글 디렉터리/it's \$x.txt"; mkf "$f" old-k
w=$(le begin "$f" 2>"$OUT")
check "3k begin 안내 = 작은따옴표 리터럴" grep -qF "교체 = bash '$LER' commit '$RR/한글 디렉터리/it'\''s \$x.txt' · 취소" "$OUT"
printf 'mine-k\n' > "$w"; printf 'theirs-k\n' > "$f"
le commit "$f" >"$OUT" 2>&1
check "3k 복구 안내 abort 줄 리터럴" grep -qxF "  bash '$LER' abort '$RR/한글 디렉터리/it'\''s \$x.txt'" "$OUT"
check "3k \$'…' 이스케이프 없음" [ "$(grep -c "\$'" "$OUT")" = 0 ]
check "3k 안내된 cp → abort → begin 이 그대로 실행됨" follow_keep
check "3k 따른 뒤 보존 사본에 내 편집" [ "$(cat "$KEEP")" = mine-k ]
check "3k 따른 뒤 새 사본 = 지금 원본" [ "$(cat "$NEWW")" = theirs-k ]
le abort "$f" >/dev/null 2>&1; rm -f "$KEEP"

# 4 JSON 손상 거부(+ 고친 뒤 통과 = 음성 대조)
f="$ROOT/d4/settings.json"; mkf "$f" '{"a":1}'
w=$(le begin "$f" 2>"$OUT"); printf '{"a":\n' > "$w"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "4 손상 JSON 거부 rc 1" [ "$rc" = 1 ]
check "4 원본 불변" [ "$(cat "$f")" = '{"a":1}' ]
check "4 백업 없음" [ "$(nbak "$f")" = 0 ]
printf '{"a":2}\n' > "$w"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "4 고친 JSON 통과" [ "$rc" = 0 ]; check "4 교체됨" [ "$(cat "$f")" = '{"a":2}' ]
# 이어 붙인 객체·빈 파일 거부 — 최상위 값이 정확히 1개가 아니다
f="$ROOT/d4/cat.json"; mkf "$f" '{"a":1}'
w=$(le begin "$f" 2>"$OUT"); printf '{"a":1}{"b":2}\n' > "$w"
check "4 전제: jq -e . 는 이어 붙인 객체를 통과시킴" sh -c 'jq -e . "$1" > /dev/null' _ "$w"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "4 이어 붙인 객체 거부 rc 1" [ "$rc" = 1 ]; check "4 이어 붙인 객체 사유" grep -q 'JSON 검사 실패' "$OUT"
check "4 이어 붙인 객체 원본 불변" [ "$(cat "$f")" = '{"a":1}' ]; check "4 이어 붙인 객체 백업 없음" [ "$(nbak "$f")" = 0 ]
: > "$w"; le commit "$f" >"$OUT" 2>&1; rc=$?
check "4 빈 JSON 거부 rc 1" [ "$rc" = 1 ]
le abort "$f" >/dev/null 2>&1

# 5 셸 문법 오류 거부 — .sh · 확장자 없는 bash shebang · (음성) 파이썬 shebang 은 bash -n 대상 아님
f="$ROOT/d5/h.sh"; mkf "$f" 'echo ok'
w=$(le begin "$f" 2>"$OUT"); printf 'if then fi (\n' > "$w"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "5 .sh 문법 오류 거부 rc 1" [ "$rc" = 1 ]; check "5 .sh 원본 불변" [ "$(cat "$f")" = 'echo ok' ]
le abort "$f" >/dev/null 2>&1
f="$ROOT/d5/hook"; mkf "$f" '#!/usr/bin/env bash'
w=$(le begin "$f" 2>"$OUT"); printf '#!/usr/bin/env bash\nif then fi (\n' > "$w"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "5 bash shebang 문법 오류 거부 rc 1" [ "$rc" = 1 ]; check "5 shebang 원본 불변" [ "$(cat "$f")" = '#!/usr/bin/env bash' ]
le abort "$f" >/dev/null 2>&1
f="$ROOT/d5/tool"; mkf "$f" '#!/usr/bin/env python3'
w=$(le begin "$f" 2>"$OUT"); printf '#!/usr/bin/env python3\ndef f(x): return (x)\n' > "$w"
check "5 음성: 그 파이썬 줄은 bash -n 이 거부함" bash -c "! bash -n '$w' 2>/dev/null"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "5 음성: 파이썬 shebang 은 통과" [ "$rc" = 0 ]
# CRLF shebang · env -S bash 도 bash -n 대상
f="$ROOT/d5/crlf"; mkf "$f" '#!/bin/bash'
w=$(le begin "$f" 2>"$OUT"); printf '#!/bin/bash\r\nif then fi (\r\n' > "$w"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "5 CRLF shebang 문법 오류 거부 rc 1" [ "$rc" = 1 ]; check "5 CRLF 사유" grep -q '셸 문법 검사 실패' "$OUT"
le abort "$f" >/dev/null 2>&1
f="$ROOT/d5/envs"; mkf "$f" '#!/usr/bin/env -S bash -e'
w=$(le begin "$f" 2>"$OUT"); printf '#!/usr/bin/env -S bash -e\nif then fi (\n' > "$w"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "5 env -S bash 문법 오류 거부 rc 1" [ "$rc" = 1 ]; check "5 env -S 사유" grep -q '셸 문법 검사 실패' "$OUT"
le abort "$f" >/dev/null 2>&1

# 6 실행 비트·권한 유지 — 편집 도구처럼 새 파일로 다시 써서(umask 022 → 644) 권한이 바뀐 사본
f="$ROOT/d6/run.sh"; mkf "$f" 'echo a'; chmod 755 "$f"
w=$(le begin "$f" 2>"$OUT"); ( umask 022; printf 'echo b\n' > "$w.tmp" ); mv -f "$w.tmp" "$w"
check "6 전제: 사본 실행 비트 사라짐" [ "$(stat -f %Lp "$w")" = 644 ]
le commit "$f" >"$OUT" 2>&1; rc=$?
check "6 commit rc 0" [ "$rc" = 0 ]; check "6 실행 비트 유지 755" [ "$(stat -f %Lp "$f")" = 755 ]
check "6 755 내용 교체" [ "$(cat "$f")" = 'echo b' ]
f="$ROOT/d6/secret.conf"; mkf "$f" s; chmod 600 "$f"
w=$(le begin "$f" 2>"$OUT"); ( umask 022; printf 't\n' > "$w.tmp" ); mv -f "$w.tmp" "$w"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "6 600 commit rc 0" [ "$rc" = 0 ]; check "6 600 유지" [ "$(stat -f %Lp "$f")" = 600 ]
check "6 600 내용 교체" [ "$(cat "$f")" = t ]

# 7 begin 재호출 거부 — 같은 경로·심링크 경로 모두, 원래 사본은 그대로
f="$ROOT/d7/c.txt"; mkf "$f" old; ln -s c.txt "$ROOT/d7/l"
w=$(le begin "$f" 2>"$OUT"); printf 'mine\n' > "$w"
le begin "$f" >"$OUT" 2>&1; rc=$?
check "7 재호출 거부 rc 1" [ "$rc" = 1 ]; check "7 사유" grep -q '진행 중인 편집 있음' "$OUT"
check "7 사본 경로·abort 가 사본을 지운다는 안내" grep -qF "사본: $w · 내가 begin 한 것이면 그 사본을 이어 편집해 commit(abort 는 사본을 지운다" "$OUT"
le begin "$ROOT/d7/l" >"$OUT" 2>&1; rc=$?
check "7 심링크로 재호출 거부" [ "$rc" = 1 ]; check "7 심링크 사유" grep -q '진행 중인 편집 있음' "$OUT"
check "7 사본 보존" [ "$(cat "$w")" = mine ]

# 8 abort 정리 — 사본·상태 삭제, 원본 불변, 뒤이은 commit 은 거부
le abort "$f" >"$OUT" 2>&1; rc=$?
check "8 abort rc 0" [ "$rc" = 0 ]
check "8 사본 삭제" [ ! -e "$w" ]; check "8 상태 정리" [ "$(nstate)" = 0 ]
check "8 원본 불변" [ "$(cat "$f")" = old ]; check "8 백업 없음" [ "$(nbak "$f")" = 0 ]
le commit "$f" >"$OUT" 2>&1; rc=$?
check "8 abort 뒤 commit 거부" [ "$rc" = 1 ]; check "8 사유" grep -q '진행 중인 편집 없음' "$OUT"

# 9 입력 검증 — 사용법 exit 2, 없는 파일·디렉터리·끊긴 링크 exit 1
le >"$OUT" 2>&1; check "9 인자 없음 exit 2" [ $? = 2 ]
le frob "$f" >"$OUT" 2>&1; check "9 모르는 명령 exit 2" [ $? = 2 ]
le begin >"$OUT" 2>&1; check "9 파일 인자 없음 exit 2" [ $? = 2 ]
le begin "$ROOT/none" >"$OUT" 2>&1; check "9 없는 파일 exit 1" [ $? = 1 ]
le begin "$ROOT/d7" >"$OUT" 2>&1; check "9 디렉터리 exit 1" [ $? = 1 ]
ln -s nowhere "$ROOT/d7/dangling"; le begin "$ROOT/d7/dangling" >"$OUT" 2>&1; check "9 끊긴 링크 exit 1" [ $? = 1 ]
check "9 거부 뒤 상태 없음" [ "$(nstate)" = 0 ]

# 10 상태 디렉터리 하이재킹 방지 — 권한 700 아님·심링크·소유자 다름(stat 스텁으로 uid 를 바꿔 흉내)이면 거부
mv "$BASE" "$BASE.keep"
mkdir -m 755 "$BASE"; le begin "$f" >"$OUT" 2>&1; rc=$?
check "10 권한 755 거부" [ "$rc" = 1 ]; check "10 사유" grep -q '700 이 아님' "$OUT"
rmdir "$BASE"; mkdir -m 700 "$ROOT/evil"; ln -s "$ROOT/evil" "$BASE"
le begin "$f" >"$OUT" 2>&1; rc=$?
check "10 심링크 거부" [ "$rc" = 1 ]; check "10 심링크 대상에 쓰지 않음" [ -z "$(ls -A "$ROOT/evil")" ]
check "10 심링크 사유" grep -q '없거나 심링크임' "$OUT"
rm "$BASE"; mv "$BASE.keep" "$BASE"
check "10 전제: 스텁이 uid 를 바꿈" [ "$(PATH="$STUB:$PATH" STUB_FMT=%u STUB_PFX="$BASE" STUB_VAL=0 stat -f %u "$BASE")" = 0 ]
PATH="$STUB:$PATH" STUB_FMT=%u STUB_PFX="$BASE" STUB_VAL=0 le begin "$f" >"$OUT" 2>&1; rc=$?
check "10 소유자 다름 거부" [ "$rc" = 1 ]; check "10 소유자 사유" grep -q '소유자가 내가 아님' "$OUT"
check "10 소유자 다름 상태 없음" [ "$(nstate)" = 0 ]
# 진행 중 상태 디렉터리가 심링크로 바뀌면 commit·abort 거부
f="$ROOT/d10/s.txt"; mkf "$f" old
w=$(le begin "$f" 2>"$OUT"); SDx=$(dirname "$w"); printf 'mine\n' > "$w"
mv "$SDx" "$SDx.real"; ln -s "$SDx.real" "$SDx"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "10 상태 심링크 commit 거부" [ "$rc" = 1 ]; check "10 상태 심링크 원본 불변" [ "$(cat "$f")" = old ]
check "10 상태 심링크 백업 없음" [ "$(nbak "$f")" = 0 ]
le abort "$f" >"$OUT" 2>&1; rc=$?
check "10 상태 심링크 abort 거부" [ "$rc" = 1 ]; check "10 상태 심링크 사본 남음" [ "$(cat "$SDx.real/edit-s.txt")" = mine ]
rm "$SDx"; mv "$SDx.real" "$SDx"; le abort "$f" >/dev/null 2>&1

# 12 begin 안내 — 배치 판정 대상 줄·층 표시(가짜 HOME), 다음 명령은 절대경로·인용되어 그대로 실행된다
H="$ROOT/home"
for pl in '.claude/CLAUDE.md|전역 규약' '.claude-team/rules-lite.md|팀 좌석 규약' '.claude/hooks/x.sh|전역 훅' \
          '.claude/settings.json|전역 settings' '.claude/agent-scaffold/a.tmpl|스캐폴드' 'other.txt|대조 목록 밖'; do
  p=${pl%%|*}; L=${pl#*|}; mkf "$H/$p" '{}'   # 내용 = JSON(begin 이 가짜 HOME 의 settings.json 을 읽기 제한 대조에 읽는다)
  HOME="$H" le begin "$H/$p" >/dev/null 2>"$OUT"
  check "12 배치 판정 대상 줄 ($p)" grep -q "^live-edit: 배치 판정 대상: /.*/$p (전역 규약·좌석 규약·훅·settings 등 — 그 층의 전파 규칙을 따를 것)$" "$OUT"
  check "12 층 = $L ($p)" grep -q "^live-edit: 층 = $L" "$OUT"
  le abort "$H/$p" >/dev/null 2>&1
done
f="$ROOT/d 12/a b.txt"; mkf "$f" old
w=$(le begin "$f" 2>"$OUT"); printf 'new\n' > "$w"
cmd=$(sed -n 's/^live-edit: 위 사본을 편집한 뒤 교체 = \(bash .*\) · 취소 = bash .*/\1/p' "$OUT")
check "12 다음 명령이 절대경로(작은따옴표 인용)" grep -q "^bash '/.*/live-edit.sh' commit '/" <<< "$cmd"
eval "$cmd" >"$OUT" 2>&1; rc=$?
check "12 안내된 commit 명령이 그대로 실행됨" [ "$rc" = 0 ]; check "12 공백 경로 교체" [ "$(cat "$f")" = new ]

# 13 세션 소유권 — 다른 세션·빈 값의 commit·abort 거부, begin 재호출은 시작 시각·owner 표시, LIVE_EDIT_FORCE=1 우회
f="$ROOT/d13/o.txt"; mkf "$f" old
w=$(CLAUDE_CODE_SESSION_ID=s1 le begin "$f" 2>"$OUT"); SDo=$(dirname "$w"); printf 'mine\n' > "$w"
CLAUDE_CODE_SESSION_ID=s2 le commit "$f" >"$OUT" 2>&1; rc=$?
check "13 다른 세션 commit 거부 rc 1" [ "$rc" = 1 ]
check "13 사유에 owner·시작·지금 세션" grep -Eq 'begin 때 owner\(s1, 시작 [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\)와 지금 CLAUDE_CODE_SESSION_ID\(s2\)가 다름 — 거부' "$OUT"
check "13 손대지 말고 알림 안내" grep -q '내가 begin 한 것이 아니면 손대지 말고 사용자에게 알린다' "$OUT"
check "13 우회 안내" grep -q 'LIVE_EDIT_FORCE=1' "$OUT"
check "13 원본 불변" [ "$(cat "$f")" = old ]; check "13 사본 불변" [ "$(cat "$w")" = mine ]; check "13 백업 없음" [ "$(nbak "$f")" = 0 ]
le commit "$f" >"$OUT" 2>&1; rc=$?
check "13 세션 값 없는 commit 거부" [ "$rc" = 1 ]; check "13 빈 값 표시" grep -q 'CLAUDE_CODE_SESSION_ID(빈 값)가 다름' "$OUT"
CLAUDE_CODE_SESSION_ID=s2 le abort "$f" >"$OUT" 2>&1; rc=$?
check "13 다른 세션 abort 거부" [ "$rc" = 1 ]; check "13 abort 거부 뒤 사본 남음" [ "$(cat "$w")" = mine ]
CLAUDE_CODE_SESSION_ID=s2 le begin "$f" >"$OUT" 2>&1; rc=$?
check "13 begin 재호출 거부" [ "$rc" = 1 ]
check "13 진행 중 메시지에 시작·owner" grep -Eq '진행 중인 편집 있음\(시작 [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} · owner s1\)' "$OUT"
printf 'a b' > "$SDo/owner"
CLAUDE_CODE_SESSION_ID='a b' le commit "$f" >"$OUT" 2>&1; rc=$?
check "13 owner 값 변조 거부" [ "$rc" = 1 ]; check "13 owner 변조 사유" grep -q 'owner·시작 시각 값이 없거나 잘못됨' "$OUT"
printf 's1' > "$SDo/owner"; printf '12x' > "$SDo/started"
CLAUDE_CODE_SESSION_ID=s1 le commit "$f" >"$OUT" 2>&1; rc=$?
check "13 시작 시각 변조 거부" [ "$rc" = 1 ]; check "13 시작 시각 변조 사유" grep -q 'owner·시작 시각 값이 없거나 잘못됨' "$OUT"
check "13 원본 여전히 불변" [ "$(cat "$f")" = old ]
# 시작 시각 = 있는 파일 경로 — date -r 이 받는 값이라 숫자 검사로만 걸린다
check "13 전제: date -r 은 파일 경로도 받음" sh -c 'date -r "$1" +%Y > /dev/null' _ "$f"
printf '%s' "$f" > "$SDo/started"
CLAUDE_CODE_SESSION_ID=s1 le commit "$f" >"$OUT" 2>&1; rc=$?
check "13 시작 시각 = 파일 경로 거부" [ "$rc" = 1 ]; check "13 파일 경로 사유" grep -q 'owner·시작 시각 값이 없거나 잘못됨' "$OUT"
check "13 파일 경로 뒤 원본 불변" [ "$(cat "$f")" = old ]
date +%s > "$SDo/started"
CLAUDE_CODE_SESSION_ID=s1 le commit "$f" >"$OUT" 2>&1; rc=$?
check "13 같은 세션 commit 통과" [ "$rc" = 0 ]; check "13 같은 세션 교체" [ "$(cat "$f")" = mine ]
w=$(CLAUDE_CODE_SESSION_ID=s1 le begin "$f" 2>"$OUT")
CLAUDE_CODE_SESSION_ID=s2 LIVE_EDIT_FORCE=1 le abort "$f" >"$OUT" 2>&1; rc=$?
check "13 LIVE_EDIT_FORCE=1 abort 통과" [ "$rc" = 0 ]
check "13 우회 경고" grep -Eq '경고: begin 때 owner\(s1, 시작 [^)]*\)와 지금 CLAUDE_CODE_SESSION_ID\(s2\)가 다름 — LIVE_EDIT_FORCE=1 로 진행' "$OUT"
check "13 우회 뒤 상태 정리" [ "$(nstate)" = 0 ]
CLAUDE_CODE_SESSION_ID='s1;x' le begin "$f" >"$OUT" 2>&1; rc=$?
check "13 이상한 세션 id 로 begin 거부" [ "$rc" = 1 ]; check "13 이상한 id 상태 없음" [ "$(nstate)" = 0 ]

# 14 거부 분기 — 각각 rc 1·사유·원본(·사본) 불변
# 14a 같은 초 백업 이름 — 지금·+1·+2초 이름을 미리 만들어 둔다(기존 백업도 덮지 않음)
f="$ROOT/d14a/a.txt"; mkf "$f" old
w=$(le begin "$f" 2>"$OUT"); printf 'mine\n' > "$w"
now=$(date +%s); for k in 0 1 2; do printf 'prev\n' > "$f.bak-le-$(date -r $((now+k)) +%Y%m%d-%H%M%S)"; done
le commit "$f" >"$OUT" 2>&1; rc=$?
check "14a 백업 이름 충돌 거부 rc 1" [ "$rc" = 1 ]; check "14a 사유" grep -q '백업 이름이 이미 있음' "$OUT"
check "14a 원본 불변" [ "$(cat "$f")" = old ]; check "14a 사본 불변" [ "$(cat "$w")" = mine ]
check "14a 기존 백업 불변" [ "$(cat "$f".bak-le-* | sort -u)" = prev ]; check "14a 백업 수 그대로 3" [ "$(nbak "$f")" = 3 ]
le abort "$f" >/dev/null 2>&1
# 14b 다른 볼륨 — 상태 디렉터리 쪽 -f %d 만 다르게
f="$ROOT/d14b/a.txt"; mkf "$f" old
check "14b 전제: 스텁이 볼륨 번호를 바꿈" [ "$(PATH="$STUB:$PATH" STUB_FMT=%d STUB_PFX="$BASE/" STUB_VAL=999999 stat -f %d "$BASE/x")" = 999999 ]
PATH="$STUB:$PATH" STUB_FMT=%d STUB_PFX="$BASE/" STUB_VAL=999999 le begin "$f" >"$OUT" 2>&1; rc=$?
check "14b 다른 볼륨 거부 rc 1" [ "$rc" = 1 ]; check "14b 사유" grep -q '다른 볼륨' "$OUT"
check "14b 상태 정리" [ "$(nstate)" = 0 ]; check "14b 원본 불변" [ "$(cat "$f")" = old ]
# 14c target 불일치 — $SD/target 변조
f="$ROOT/d14c/a.txt"; mkf "$f" old
w=$(le begin "$f" 2>"$OUT"); SDc=$(dirname "$w"); printf 'mine\n' > "$w"; tgt=$(cat "$SDc/target")
printf '%s' "$ROOT/elsewhere" > "$SDc/target"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "14c target 변조 거부 rc 1" [ "$rc" = 1 ]; check "14c 사유" grep -q '상태가 이 파일 것이 아님' "$OUT"
check "14c 원본 불변" [ "$(cat "$f")" = old ]; check "14c 사본 불변" [ "$(cat "$w")" = mine ]; check "14c 백업 없음" [ "$(nbak "$f")" = 0 ]
printf '%s' "$tgt" > "$SDc/target"; le abort "$f" >/dev/null 2>&1
# 14d 사본이 심링크 — 링크 대상·원본 불변, 원본이 링크로 바뀌지 않음
f="$ROOT/d14d/a.txt"; mkf "$f" old; mkf "$ROOT/d14d/other" other; chmod 600 "$ROOT/d14d/other"
w=$(le begin "$f" 2>"$OUT"); ln -sf "$ROOT/d14d/other" "$w"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "14d 사본 심링크 거부 rc 1" [ "$rc" = 1 ]; check "14d 사유" grep -q '사본이 없거나 일반 파일이 아님' "$OUT"
check "14d 원본은 파일" [ -f "$f" ]; check "14d 원본이 링크로 안 바뀜" [ ! -L "$f" ]; check "14d 원본 불변" [ "$(cat "$f")" = old ]
check "14d 링크 대상 권한 불변" [ "$(stat -f %Lp "$ROOT/d14d/other")" = 600 ]; check "14d 사본 그대로 링크" [ -L "$w" ]
le abort "$f" >/dev/null 2>&1
# 14e mode 값 변조
f="$ROOT/d14e/a.txt"; mkf "$f" old
w=$(le begin "$f" 2>"$OUT"); SDe=$(dirname "$w"); printf 'mine\n' > "$w"; printf x > "$SDe/mode"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "14e mode 변조 거부 rc 1" [ "$rc" = 1 ]; check "14e 사유" grep -q '상태의 권한 값이 잘못됨' "$OUT"
check "14e 원본 불변" [ "$(cat "$f")" = old ]; check "14e 사본 불변" [ "$(cat "$w")" = mine ]
le abort "$f" >/dev/null 2>&1
# 14f sha0 값 변조
f="$ROOT/d14f/a.txt"; mkf "$f" old
w=$(le begin "$f" 2>"$OUT"); SDf=$(dirname "$w"); printf 'mine\n' > "$w"; printf 'zz' > "$SDf/sha0"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "14f sha0 변조 거부 rc 1" [ "$rc" = 1 ]; check "14f 사유" grep -q '상태의 해시 값이 잘못됨' "$OUT"
check "14f 원본 불변" [ "$(cat "$f")" = old ]
le abort "$f" >/dev/null 2>&1
# 14g begin 이후 원본 권한 변경
f="$ROOT/d14g/a.txt"; mkf "$f" old; chmod 644 "$f"
w=$(le begin "$f" 2>"$OUT"); printf 'mine\n' > "$w"; chmod 600 "$f"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "14g 원본 권한 변경 거부 rc 1" [ "$rc" = 1 ]; check "14g 사유" grep -q '원본 권한이 바뀜(644 → 600)' "$OUT"
check "14g 원본 불변" [ "$(cat "$f")" = old ]; check "14g 원본 권한 그대로 600" [ "$(stat -f %Lp "$f")" = 600 ]
check "14g 사본 불변" [ "$(cat "$w")" = mine ]; check "14g 잠금 풀림" [ ! -e "$(dirname "$w")/commit.lock" ]
check "14g 보존 없이 abort 하라는 옛 안내 없음" [ "$(grep -c 'abort 후 다시 begin' "$OUT")" = 0 ]
check "14g 안내된 cp → abort → begin 이 그대로 실행됨" follow_keep
check "14g 따른 뒤 보존 사본에 내 편집" [ "$(cat "$KEEP")" = mine ]
check "14g 따른 뒤 새 begin 이 지금 권한(600)을 기록" [ "$(cat "$(dirname "$NEWW")/mode")" = 600 ]
le abort "$f" >/dev/null 2>&1; rm -f "$KEEP"

# 15 교체 뒤 상태 정리 실패 — 경고, rc 0 유지
f="$ROOT/d15/c.txt"; mkf "$f" old
w=$(le begin "$f" 2>"$OUT"); SDg=$(dirname "$w"); printf 'new\n' > "$w"
mkdir "$SDg/lock"; : > "$SDg/lock/f"; chmod 500 "$SDg/lock"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "15 정리 실패에도 rc 0" [ "$rc" = 0 ]; check "15 교체됨" [ "$(cat "$f")" = new ]
check "15 결과 한 줄" grep -q '^live-edit: 교체함 ' "$OUT"; check "15 정리 실패 경고" grep -q '경고: 교체는 끝났지만 상태 정리 실패' "$OUT"
chmod 700 "$SDg/lock"; rm -rf "$SDg"

# 16 commit·abort 상호 배제 — B 의 commit 이 잠금을 잡고 백업(ln) 직전에 멈춘 동안 A 의 commit·abort 는 거부되고 B 의 잠금은 그대로,
#    B 는 끝까지 교체한다(백업 1개 = 옛 내용 — 유실 0).
f="$ROOT/d16/a.txt"; mkf "$f" old
w=$(le begin "$f" 2>"$OUT"); SDh=$(dirname "$w"); printf 'new\n' > "$w"
HOLD="$ROOT/hold16"
( PATH="$STUB:$PATH" LN_HOLD="$HOLD" le commit "$f" >"$ROOT/out16b" 2>&1; echo "$?" > "$ROOT/rc16b" ) &
waitfor "$HOLD.in"
check "16 전제: B 가 ln 직전에 멈춤" [ -e "$HOLD.in" ]; check "16 전제: B 가 잠금을 잡음" [ -d "$SDh/commit.lock" ]
p16=; t16=; read -r p16 t16 _ 2>/dev/null < "$SDh/commit.lock/pid"
check "16 잠금 pid = 살아 있는 B" sh -c '[ -n "$1" ] && kill -0 "$1"' _ "$p16"; check "16 잠금 시각 = 숫자" grep -Eqx '[0-9]+' <<< "$t16"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "16 A commit 거부 rc 1" [ "$rc" = 1 ]; check "16 A commit 사유" grep -q 'commit·abort 잠금이 있음' "$OUT"
le abort "$f" >"$OUT" 2>&1; rc=$?
check "16 A abort 거부 rc 1" [ "$rc" = 1 ]; check "16 A abort 사유" grep -q 'commit·abort 잠금이 있음' "$OUT"
check "16 거부한 쪽이 B 의 잠금을 풀지 않음" [ -f "$SDh/commit.lock/pid" ]; check "16 A 거부 안내에 B 의 pid" grep -q "kill -0 $p16 가 실패할 때만" "$OUT"; check "16 거부 뒤 사본 남음" [ "$(cat "$w")" = new ]
: > "$HOLD.go"; wait
check "16 B commit rc 0" [ "$(cat "$ROOT/rc16b")" = 0 ]; check "16 교체됨" [ "$(cat "$f")" = new ]
check "16 백업 1개" [ "$(nbak "$f")" = 1 ]; check "16 백업 = 옛 내용" [ "$(cat "$f".bak-le-*)" = old ]
check "16 상태 정리(잠금 포함)" [ "$(nstate)" = 0 ]

# 17 남은 잠금 — commit 은 거부하고 잠금을 지우지 않는다. 안내에 잡은 실행의 pid 와 kill -0 확인, 확인 뒤 안내된 rm -rf 를 그대로 실행하면 통과
#    17n = pid 기록이 없는 잠금(mkdir 만) — 기록 없음을 알리고 같은 rm -rf 명령을 낸다
f="$ROOT/d17/a.txt"; mkf "$f" old
w=$(le begin "$f" 2>"$OUT"); SDl=$(dirname "$w"); printf 'new\n' > "$w"; mkdir "$SDl/commit.lock"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "17n pid 없는 잠금 거부 rc 1" [ "$rc" = 1 ]; check "17n 사유 = pid 기록 없음" grep -q '잠금이 있음(pid 기록 없음·읽을 수 없음)' "$OUT"
check "17n stderr 에 셸 오류 줄 없음" [ "$(grep -c 'No such file' "$OUT")" = 0 ]
check "17n rm -rf 안내" grep -qF "확인했을 때만 풀기 = rm -rf '$SDl/commit.lock'" "$OUT"
sh -c 'exit 0' & dead=$!; wait "$dead"
check "17 전제: 기록할 pid 가 죽은 실행" sh -c '! kill -0 "$1" 2>/dev/null' _ "$dead"
printf '%s %s\n' "$dead" "$(date +%s)" > "$SDl/commit.lock/pid"
le commit "$f" >"$OUT" 2>&1; rc=$?
check "17 남은 잠금 거부 rc 1" [ "$rc" = 1 ]; check "17 잠금 그대로" [ -f "$SDl/commit.lock/pid" ]
check "17 원본 불변" [ "$(cat "$f")" = old ]; check "17 사본 불변" [ "$(cat "$w")" = new ]
check "17 pid·시각 표시" grep -Eq "잠금이 있음\(잡은 실행 pid $dead · 시각 [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\)" "$OUT"
cmd=$(sed -n "s/.*kill -0 $dead 가 실패할 때만 풀기 = \(rm -rf .*\)\$/\1/p" "$OUT")
check "17 kill -0 확인 뒤 rm -rf 안내" grep -q "^rm -rf '/" <<< "$cmd"
eval "$cmd"; le commit "$f" >"$OUT" 2>&1; rc=$?
check "17 잠금을 푼 뒤 commit 통과" [ "$rc" = 0 ]; check "17 교체됨" [ "$(cat "$f")" = new ]

# 18 시그널 — 잠금을 잡은 commit 이 TERM 을 받아도 잠금이 풀린다(원본 불변·사본 남음)
f="$ROOT/d18/a.txt"; mkf "$f" old
w=$(le begin "$f" 2>"$OUT"); SDs=$(dirname "$w"); printf 'new\n' > "$w"
HOLD="$ROOT/hold18"
PATH="$STUB:$PATH" LN_HOLD="$HOLD" bash "$LE" commit "$f" >"$OUT" 2>&1 & pid=$!
waitfor "$HOLD.in"
check "18 전제: 잠금 잡힘" [ -d "$SDs/commit.lock" ]
kill -TERM "$pid"; : > "$HOLD.go"; wait "$pid"; rc=$?; waitfor "$HOLD.done"
check "18 TERM 뒤 rc ≠ 0" [ "$rc" != 0 ]; check "18 TERM 뒤 잠금 풀림" [ ! -e "$SDs/commit.lock" ]
check "18 원본 불변" [ "$(cat "$f")" = old ]; check "18 사본 남음" [ "$(cat "$w")" = new ]
le abort "$f" >/dev/null 2>&1

# 19 백업 이름 선점 — 이름 검사 뒤 ln 직전에 그 이름이 생기면(스텁이 흉내) 거부, 그 파일은 덮지도 지우지도 않는다
f="$ROOT/d19/a.txt"; mkf "$f" old
w=$(le begin "$f" 2>"$OUT"); SDp=$(dirname "$w"); printf 'mine\n' > "$w"
PATH="$STUB:$PATH" LN_PLANT=theirs-bak le commit "$f" >"$OUT" 2>&1; rc=$?
check "19 선점 거부 rc 1" [ "$rc" = 1 ]; check "19 사유" grep -q '백업 이름이 이미 있음' "$OUT"
check "19 선점한 파일 1개 그대로" [ "$(nbak "$f")" = 1 ]; check "19 선점한 내용 불변" [ "$(cat "$f".bak-le-*)" = theirs-bak ]
check "19 원본 불변" [ "$(cat "$f")" = old ]; check "19 사본 불변" [ "$(cat "$w")" = mine ]; check "19 잠금 풀림" [ ! -e "$SDp/commit.lock" ]
le abort "$f" >/dev/null 2>&1

# 20 판정과 잠금 사이 교체 — A 의 commit·abort 가 상태 확인 뒤 잠금(mkdir) 직전에 멈춘 사이 A 가 끝내고 C 가 새로 begin·편집하면,
#    풀린 A 는 C 의 사본을 교체·삭제하지 않고 거부한다(잠금은 풀고 C 의 상태·사본은 그대로). 이어서 같은 owner 의 새 begin(시작 시각만 다름)도 거부.
# $1 = 멈출 명령(commit|abort), $2 = 사이에 A 가 끝내는 명령(abort|commit), $3 = C 의 세션 id, $4 = 이름 → R20(rc)·W20(C 의 사본)·SD20·F20·P20(풀기 전 C 의 begin 이 섬 = 1)
race20() {
  local f="$ROOT/d20$4/a.txt" w hold="$ROOT/hold20$4"
  mkf "$f" old
  w=$(CLAUDE_CODE_SESSION_ID=sA le begin "$f" 2>"$OUT"); SD20=$(dirname "$w"); printf 'A-EDIT\n' > "$w"
  printf '%s' $(( $(date +%s) - 100 )) > "$SD20/started"   # A 의 시작 시각을 앞당겨 C 의 begin 과 다른 값으로(같은 초 회피)
  ( PATH="$STUB:$PATH" MKDIR_HOLD="$hold" CLAUDE_CODE_SESSION_ID=sA le "$1" "$f" >"$ROOT/out20$4" 2>&1; echo "$?" > "$ROOT/rc20$4" ) &
  waitfor "$hold.in"
  CLAUDE_CODE_SESSION_ID=sA le "$2" "$f" >/dev/null 2>&1
  W20=$(CLAUDE_CODE_SESSION_ID="$3" le begin "$f" 2>/dev/null); printf 'C-HALF-EDIT\n' > "$W20"
  P20=0; [ -f "$W20" ] && [ "$(cat "$SD20/owner")" = "$3" ] && P20=1   # 풀기 전에 C 의 begin 이 섰는지
  : > "$hold.go"; wait
  R20=$(cat "$ROOT/rc20$4"); F20=$f; cp "$ROOT/out20$4" "$OUT"
}
race20 commit abort sC c
check "20c 전제: 풀기 전에 C 의 begin 이 섬" [ "$P20" = 1 ]
check "20c 멈춘 commit 거부 rc 1" [ "$R20" = 1 ]; check "20c 원본 불변(C 의 반쯤 편집이 안 들어감)" [ "$(cat "$F20")" = old ]
check "20c C 의 사본 그대로" [ "$(cat "$W20")" = C-HALF-EDIT ]; check "20c 백업 없음" [ "$(nbak "$F20")" = 0 ]
check "20c 잠금 풀림" [ ! -e "$SD20/commit.lock" ]; check "20c C 의 owner 그대로" [ "$(cat "$SD20/owner")" = sC ]
CLAUDE_CODE_SESSION_ID=sC le abort "$F20" >/dev/null 2>&1
race20 abort commit sC a
check "20a 전제: 풀기 전에 C 의 begin 이 섬" [ "$P20" = 1 ]
check "20a 멈춘 abort 거부 rc 1" [ "$R20" = 1 ]; check "20a C 의 사본 그대로" [ "$(cat "$W20")" = C-HALF-EDIT ]
check "20a 잠금 풀림" [ ! -e "$SD20/commit.lock" ]
CLAUDE_CODE_SESSION_ID=sC le abort "$F20" >/dev/null 2>&1
race20 commit abort sA s
check "20s 전제: 풀기 전에 같은 owner 의 새 begin 이 섬" [ "$P20" = 1 ]
check "20s 같은 owner 새 begin 에 멈춘 commit 거부 rc 1" [ "$R20" = 1 ]; check "20s 사유" grep -q '잠금 전후로 상태의 owner·시작 시각이 다름' "$OUT"
check "20s 원본 불변" [ "$(cat "$F20")" = old ]; check "20s 새 사본 그대로" [ "$(cat "$W20")" = C-HALF-EDIT ]
check "20s 잠금 풀림" [ ! -e "$SD20/commit.lock" ]
CLAUDE_CODE_SESSION_ID=sA le abort "$F20" >/dev/null 2>&1

# 21 읽기 제한 대상 begin 거부 — 가짜 HOME 의 settings.json Read 규칙(deny·ask)이 대상을 덮으면 rc 1·규칙 사유, 상태·사본 없음,
#    출력·상태 폴더에 값 없음(각 경우 뒤 abort 로 정리 — 수리 전 판에서도 경우끼리 엮이지 않게). 안내 명령은 그대로 따르면 출력 없이 원본에 줄을 더한다.
#    음성 = 규칙 밖 대상(CLAUDE.md·settings.json 자신·plain.txt)은 begin 이 선다. 규칙을 읽지 못하면(JSON 깨짐·deny 형식·괄호 안 닫힘·끊긴 링크) 규칙 밖 대상도 거부하되
#    깨진 settings 파일 자신은 경고와 함께 begin 이 선다. 두 번째 출처(CLAUDE_CONFIG_DIR 의 settings.json)·상대 CLAUDE_CONFIG_DIR·빈 HOME·상위 디렉터리 탐색 권한 없음.
#    규칙 꼴 = **/ 디렉터리 0개 · 고정 부분 끝이 심링크 디렉터리 · /p(settings 디렉터리 기준) · NFC 규칙과 NFD 파일명 · 상대 ../ · 앞뒤 공백. 남은 이전 상태는 abort 안내.
H21="$ROOT/h21"; V21='SECRET-VALUE-21'; SJ21="$H21/.claude/settings.json"
mkf "$H21/.claude/scrub-names.txt" "$V21"; mkf "$H21/.ssh/id_test" "$V21"; mkf "$H21/askdir/f.txt" "$V21"; mkf "$H21/plain.txt" "$V21"
mkf "$ROOT/d21/deep/x.env" "$V21"; mkf "$ROOT/abs21/k.txt" "$V21"; mkf "$H21/.claude/CLAUDE.md" ok
mkf "$H21/.claude/other-secret.txt" "$V21"; mkf "$H21/dirrule/sub/f.txt" "$V21"
ln -s "$H21/plain.txt" "$H21/named-link"; ln -s "$H21/.claude/scrub-names.txt" "$ROOT/d21/to-secret"
mkf "$H21/.env21" "$V21"; mkf "$H21/vaultreal21/k" "$V21"; ln -s "$H21/vaultreal21" "$H21/vault21"
mkf "$H21/sreal21/k" "$V21"; ln -s "$H21/sreal21" "$H21/.claude/secrets21"
mkf "$ROOT/top21.txt" "$V21"; mkf "$H21/ws21.txt" "$V21"; mkf "$H21/later21.txt" "$V21"
NFD21=$(python3 -I -c 'import sys, unicodedata; sys.stdout.write(unicodedata.normalize("NFD", sys.argv[1]))' '한21.txt'); mkf "$H21/$NFD21" "$V21"
jq -n --arg abs "Read(/$ROOT/abs21/**)" '{permissions:{
  deny:["Bash(rm *)","Read(~/.ssh/**)","Read(~/.claude/scrub-names.txt)","Read(~/named-link)",$abs,"Read(*.env)",
        "Read(~/.claude/OTHER-Secret.TXT)","Read(~/dirrule)",
        "Read(~/**/.env21)","Read(~/vault21)","Read(/secrets21/**)","Read(~/한21.txt)","Read(../top21.txt)","Read( ~/ws21.txt )"],
  ask:["Read(~/askdir/*)"]}}' > "$SJ21"
cp "$SJ21" "$ROOT/sj21.good"
noval() { grep -rqF -- "$V21" "$OUT" "$BASE"; [ $? = 1 ]; }   # 1 = 찾지 못함(2 = grep 오류는 통과로 치지 않는다)
r21() {  # $1 = 이름 · $2 = begin 인자 · $3 = 사유 줄에 있어야 할 규칙 표기(고정 문자열) — HOME=$H21(그 밖 env 는 호출 앞에)
  HOME="$H21" le begin "$2" >"$OUT" 2>&1; local rc=$?
  check "21 $1 거부 rc 1" [ "$rc" = 1 ]; check "21 $1 사유" grep -qF -- "$3" "$OUT"
  check "21 $1 상태·사본 없음" [ "$(nstate)" = 0 ]; check "21 $1 출력·상태 폴더에 값 없음" noval
  HOME="$H21" le abort "$2" >/dev/null 2>&1
}
# 안내 줄의 예시 명령에 <값> 을 넣어 그대로 실행 → 출력 없음·원본 끝 줄 = 넣은 값
follow21() {
  local ex out
  ex=$(sed -n 's/^live-edit: 값을 화면에 내지 않고 고친다 — 출력이 없는 셸 명령으로 원본을 직접 고치고(예: 줄 추가 = \(.*\) · 파일 끝에 줄바꿈이 없으면 형식을 .* 로), 그게 안 되면 사용자에게 직접 편집을 요청한다$/\1/p' "$OUT")
  [ -n "$ex" ] || return 1
  ex=${ex//<값>/NEW-21}; out=$(eval "$ex") || return 1
  [ -z "$out" ] && [ "$(tail -n 1 "$H21/.claude/scrub-names.txt")" = NEW-21 ]
}
check "21 전제: 시작 전 상태 없음" [ "$(nstate)" = 0 ]
r21 "deny 파일" "$H21/.claude/scrub-names.txt" 'permissions.deny "Read(~/.claude/scrub-names.txt)"'
check "21 안내 명령을 따르면 출력 없이 원본에 줄 추가" follow21
r21 "deny ** 아래" "$H21/.ssh/id_test" 'permissions.deny "Read(~/.ssh/**)"'
r21 "심링크 → 막힌 파일(실경로 대조)" "$ROOT/d21/to-secret" 'permissions.deny "Read(~/.claude/scrub-names.txt)"'
r21 "규칙이 이름 붙인 심링크(인자 경로 대조)" "$H21/named-link" 'permissions.deny "Read(~/named-link)"'
r21 "// 절대 규칙" "$ROOT/abs21/k.txt" "permissions.deny \"Read(/$ROOT/abs21/**)\""
RP21=$(realpath "$ROOT")
if [ "$RP21" != "$ROOT" ]; then r21 "// 절대 규칙 — 실경로 인자(규칙의 심링크 디렉터리를 푼 자리)" "$RP21/abs21/k.txt" "permissions.deny \"Read(/$ROOT/abs21/**)\""
else echo "SKIP 21 // 실경로 인자 — 시험 폴더가 심링크 디렉터리 아래가 아님"; fi
r21 "상대 규칙(어느 깊이든)" "$ROOT/d21/deep/x.env" 'permissions.deny "Read(*.env)"'
r21 "ask 규칙" "$H21/askdir/f.txt" 'permissions.ask "Read(~/askdir/*)"'
if [ -e "$H21/.CLAUDE/SCRUB-NAMES.TXT" ]; then r21 "대소문자만 다른 인자" "$H21/.CLAUDE/SCRUB-NAMES.TXT" 'permissions.deny "Read(~/.claude/scrub-names.txt)"'
else echo "SKIP 21 대소문자 — 대소문자를 가리는 볼륨"; fi
r21 "규칙 쪽 대소문자만 다름" "$H21/.claude/other-secret.txt" 'permissions.deny "Read(~/.claude/OTHER-Secret.TXT)"'
r21 "디렉터리 규칙 아래 파일" "$H21/dirrule/sub/f.txt" 'permissions.deny "Read(~/dirrule)"'
r21 "**/ 디렉터리 0개" "$H21/.env21" 'permissions.deny "Read(~/**/.env21)"'
r21 "고정 부분 끝이 심링크 디렉터리(실경로 인자)" "$H21/vaultreal21/k" 'permissions.deny "Read(~/vault21)"'
r21 "/p = settings 디렉터리 기준(그 아래 심링크의 실경로 인자)" "$H21/sreal21/k" 'permissions.deny "Read(/secrets21/**)"'
r21 "NFC 규칙·NFD 파일명" "$H21/$NFD21" 'permissions.deny "Read(~/한21.txt)"'
r21 "상대 ../ 규칙" "$ROOT/top21.txt" 'permissions.deny "Read(../top21.txt)"'
r21 "앞뒤 공백 규칙" "$H21/ws21.txt" 'permissions.deny "Read( ~/ws21.txt )"'
for t21 in "$H21/.claude/CLAUDE.md" "$SJ21" "$H21/plain.txt"; do
  w=$(HOME="$H21" le begin "$t21" 2>"$OUT"); rc=$?
  check "21 음성: 규칙 밖 ${t21##*/} begin rc 0" [ "$rc" = 0 ]; check "21 음성: 규칙 밖 ${t21##*/} 사본" [ -f "$w" ]
  HOME="$H21" le abort "$t21" >/dev/null 2>&1
done
i=0
for bad in 'not json' '{"permissions":{"deny":"Read(x)"}}' '{"permissions":{"deny":["Read(x"]}}' LINK; do
  i=$((i+1))
  if [ "$bad" = LINK ]; then mv "$SJ21" "$SJ21.off"; ln -s nowhere "$SJ21"; else printf '%s' "$bad" > "$SJ21"; fi
  HOME="$H21" le begin "$H21/.claude/CLAUDE.md" >"$OUT" 2>&1; rc=$?
  check "21 판정 불가 $i [$bad] 거부 rc 1" [ "$rc" = 1 ]; check "21 판정 불가 $i 사유" grep -qF '읽기 제한 규칙을 대조할 수 없음' "$OUT"
  check "21 판정 불가 $i 상태 없음" [ "$(nstate)" = 0 ]
  HOME="$H21" le abort "$H21/.claude/CLAUDE.md" >/dev/null 2>&1
  if [ "$bad" != LINK ]; then   # 깨진 settings 자신은 고칠 수 있어야 한다
    w=$(HOME="$H21" le begin "$SJ21" 2>"$OUT"); rc=$?
    check "21 판정 불가 $i settings 자신 begin rc 0" [ "$rc" = 0 ]; check "21 판정 불가 $i settings 자신 사본" [ -f "$w" ]
    check "21 판정 불가 $i settings 자신 경고 줄" grep -qF '대상이 그 파일 자신이라 그 출처의 대조 없이 진행한다' "$OUT"
    HOME="$H21" le abort "$SJ21" >/dev/null 2>&1
  fi
  if [ "$bad" = LINK ]; then rm -f "$SJ21"; mv "$SJ21.off" "$SJ21"; fi
done
cp "$ROOT/sj21.good" "$SJ21"
chmod 000 "$H21/.claude"
HOME="$H21" le begin "$H21/plain.txt" >"$OUT" 2>&1; rc=$?
chmod 755 "$H21/.claude"
check "21 상위 디렉터리 탐색 권한 없음 거부 rc 1" [ "$rc" = 1 ]; check "21 상위 디렉터리 탐색 권한 없음 사유" grep -qF 'settings 가 있는지 볼 수 없음' "$OUT"
check "21 상위 디렉터리 탐색 권한 없음 상태 없음" [ "$(nstate)" = 0 ]
HOME="$H21" le abort "$H21/plain.txt" >/dev/null 2>&1
CLAUDE_CONFIG_DIR=rel21 HOME="$H21" le begin "$H21/plain.txt" >"$OUT" 2>&1; rc=$?
check "21 상대 CLAUDE_CONFIG_DIR 거부 rc 1" [ "$rc" = 1 ]; check "21 상대 CLAUDE_CONFIG_DIR 사유" grep -qF 'CLAUDE_CONFIG_DIR 가 절대경로가 아님' "$OUT"
check "21 상대 CLAUDE_CONFIG_DIR 상태 없음" [ "$(nstate)" = 0 ]
HOME="$H21" le abort "$H21/plain.txt" >/dev/null 2>&1
# 규칙이 생기기 전 begin 이 남긴 상태 — 거부하면서 abort 를 안내하고, 안내된 명령을 그대로 따르면 상태가 지워진다
HOME="$H21" le begin "$H21/later21.txt" >/dev/null 2>&1
jq '.permissions.deny += ["Read(~/later21.txt)"]' "$ROOT/sj21.good" > "$SJ21"
HOME="$H21" le begin "$H21/later21.txt" >"$OUT" 2>&1; rc=$?
check "21 남은 이전 상태 거부 rc 1" [ "$rc" = 1 ]
check "21 남은 이전 상태 abort 안내" grep -qF '이 대상의 이전 begin 상태(값이 든 사본)가 남아 있음' "$OUT"
follow21b() {
  local c
  c=$(sed -n 's/^live-edit: 이 대상의 이전 begin 상태(값이 든 사본)가 남아 있음: .* — 내가 begin 한 것이면 지운다 = \(bash .* abort .*\), 아니면 손대지 말고 사용자에게 알린다$/\1/p' "$OUT")
  [ -n "$c" ] && eval "$c" >/dev/null 2>&1 && [ "$(nstate)" = 0 ]
}
check "21 남은 이전 상태 안내된 abort 를 따르면 상태 없음" follow21b
HOME="$H21" le abort "$H21/later21.txt" >/dev/null 2>&1
cp "$ROOT/sj21.good" "$SJ21"
C21="$ROOT/c21"; mkdir -p "$C21"; printf '%s' '{"permissions":{"deny":["Read(~/plain.txt)"]}}' > "$C21/settings.json"
CLAUDE_CONFIG_DIR="$C21" HOME="$H21" le begin "$H21/plain.txt" >"$OUT" 2>&1; rc=$?
check "21 CLAUDE_CONFIG_DIR 출처 거부 rc 1" [ "$rc" = 1 ]; check "21 CLAUDE_CONFIG_DIR 출처 사유" grep -qF "$C21/settings.json 의 permissions.deny \"Read(~/plain.txt)\"" "$OUT"
check "21 CLAUDE_CONFIG_DIR 출처 상태 없음" [ "$(nstate)" = 0 ]
HOME="$H21" le abort "$H21/plain.txt" >/dev/null 2>&1
HOME= le begin "$H21/.claude/CLAUDE.md" >"$OUT" 2>&1; rc=$?
check "21 빈 HOME 거부 rc 1" [ "$rc" = 1 ]; check "21 빈 HOME 사유" grep -qF 'HOME 이 비었거나 절대경로가 아님' "$OUT"
check "21 빈 HOME 상태 없음" [ "$(nstate)" = 0 ]
HOME="$H21" le abort "$H21/.claude/CLAUDE.md" >/dev/null 2>&1
HOME=relhome21 le begin "$H21/.claude/CLAUDE.md" >"$OUT" 2>&1; rc=$?
check "21 상대 HOME 거부 rc 1" [ "$rc" = 1 ]; check "21 상대 HOME 사유" grep -qF 'HOME 이 비었거나 절대경로가 아님' "$OUT"
check "21 상대 HOME 상태 없음" [ "$(nstate)" = 0 ]
HOME="$H21" le abort "$H21/.claude/CLAUDE.md" >/dev/null 2>&1

# 11 문법 검사 — 두 파일 bash -n
check "11 bash -n live-edit.sh" bash -n "$LE"
check "11 bash -n live-edit.test.sh" bash -n "$HERE/live-edit.test.sh"

# 변이 1 — sha 대조 줄 무력화 → 시험 3(중간 변경)이 빨간불이어야 한다
MUT="$ROOT/mut"; mkdir -p "$MUT"
sed 's/if \[ "\$s1" != "\$s0" \]; then/if false; then/' "$LE" > "$MUT/live-edit.sh"
if cmp -s "$LE" "$MUT/live-edit.sh"; then : > "$OUT"; fail "변이 1 sha 대조 줄 변이 적용 실패"
else
  f="$ROOT/m1/b.txt"; mkf "$f" old
  w=$(bash "$MUT/live-edit.sh" begin "$f" 2>"$OUT"); printf 'mine\n' > "$w"; printf 'theirs\n' > "$f"
  bash "$MUT/live-edit.sh" commit "$f" >"$OUT" 2>&1; rc=$?
  if [ "$rc" = 0 ] && [ "$(cat "$f")" = mine ]; then pass; echo "MUTANT 1(sha 대조) — 다른 쪽 수정을 덮음 = 시험 3 이 빨간불(검출)"
  else fail "변이 1 sha 대조 변이가 검출되지 않음(시험 3 이 sha 대조를 보지 않는다)"; fi
fi

echo "Tests run: $T, passed: $P, failed: $F"
[ "$F" = 0 ]
