#!/usr/bin/env bash
# 라이브(~/.claude) 파일 안전 편집 — 사본에서 고치고, 원본이 그대로이고 사본이 검사를 통과할 때만 교체한다.
#   begin  <파일>  사본을 만들고 그 경로를 출력한다(편집은 사본에 — Edit 도구 가능). stderr 로 배치 판정 대상 층과 다음 명령을 알린다.
#                  읽기 제한 대상(라이브 settings 의 permissions.deny·ask 의 Read 규칙이 대상을 덮음 — 규칙을 읽지 못하면 덮는 쪽으로 보되
#                  대상이 그 settings 파일 자신이면 진행)이면 사본·상태를 만들지 않고 거부한다(사본은 TMPDIR 라 그 규칙 밖에서 값이 읽힌다) —
#                  안내 = 값을 출력하지 않는 셸 명령으로 원본을 직접 고치거나 사용자에게 편집을 요청한다. 대조 규칙 = 아래 read_guard·rmatch·pmatch 머리 주석.
#   commit <파일>  상태 디렉터리 확인 → 잠금 → (잠금 아래에서) target·owner·상태 값 확인 → begin 이후 원본 권한 불변 확인 → 사본 검사(JSON = 최상위 값 정확히 1개 jq -es 'length == 1' · 셸 = bash -n)
#                  → 원본 백업(하드링크) → 백업으로 begin 이후 원본 내용 불변 확인 → 실행 비트 등 권한 복원 → 교체.
#   abort  <파일>  상태 디렉터리 확인 → 잠금 → (잠금 아래에서) target·owner 확인 → 사본과 상태를 지운다(원본은 건드리지 않는다).
# 상태는 파일로 둔다(에이전트 Bash 는 호출마다 셸 상태가 사라진다):
#   ${TMPDIR:-/tmp}/live-edit-<uid>/<실경로 sha256 앞 12>/{target,sha0,mode,owner,started,orig,edit-<파일명>,commit.lock,changed.diff} — 사용자 전용 700, 소유자 확인.
#   orig = begin 때 원본(cp -p). 사본은 orig 에서 뜨고, commit 이 원본 변경을 거부할 때 diff -u 의 기준이 된다.
#   changed.diff = 그 거부 때의 diff -u(권한 600). 이 거부의 diff 본문은 stderr 로 내지 않고 이 파일에 쓴다 — stderr 엔 경로와 바뀐 줄 수.
#   commit.lock = commit·abort 상호 배제(mkdir). 안의 pid = 잡은 실행의 "PID 시각(epoch)". 트랩은 mkdir 이 성공한 실행에만 걸려 pid 를 지운 뒤 rmdir 하고,
#   교체·취소가 끝나면 상태 디렉터리와 함께 지운다.
#   거부 안내의 보존 사본 자리 = 상태 상위 디렉터리의 keep-<시각>-<PID>-<파일명>(abort 가 지우는 상태 디렉터리 밖).
# 설계안의 "대상과 같은 디렉터리의 사본" 대신 TMPDIR 상태 디렉터리에 둔다 — 이유: 상태 디렉터리 mkdir 하나가 원자적 잠금(중복 begin 거부)과
#   상태 보관을 겸하고, 사용자 전용 700·소유자·심링크 검사로 가둘 수 있다. 대가 ①commit 의 mv 가 한 볼륨 안의 rename 이도록 begin 이 볼륨(st_dev)을
#   대조해 다르면 거부한다 ②사본 경로는 라이브 경로 밖(TMPDIR)이라 경로로 층을 가르는 판정은 사본 경로로 층을 가르지 못한다 → begin 이 실경로의 층을 직접 알린다
#   ③같은 이유로 대상 경로에 걸린 Read 규칙이 사본 경로엔 걸리지 않는다 → begin 이 읽기 제한 대상을 거부한다(read_guard).
# owner = begin 때 env CLAUDE_CODE_SESSION_ID(없으면 빈 값). commit·abort 는 현재 값이 다르면 거부한다 — 같은 uid 의 다른 세션이 남의 편집을
#   교체·취소하지 않게. 우회 = LIVE_EDIT_FORCE=1(내 편집임을 확인했을 때만).
# 심링크 경로를 주면 링크가 가리키는 실파일을 교체한다(링크는 그대로).
# 백업 <실파일>.bak-le-<YYYYmmdd-HHMMSS> = 교체 직전 원본의 하드링크(ln — 그 이름이 이미 있으면 실패해 기존 파일을 덮지 않는다).
#   교체한 commit 의 백업은 자동으로 지우지 않는다 — 쌓이므로 교체를 확인한 뒤 보관 폴더로 옮긴다(영구 삭제는 사용자가 정한 보존 기간 뒤 · -le- = 이 도구가 만든 백업임을 이름으로 가른다).
#   교체 전에 거부한 commit 이 지우는 백업 = 그 실행의 ln 이 만든 링크(ln 이 성공한 뒤에만 그 rm 에 닿는다).
# ponytail: 백업 ln 과 mv 사이의 창에 다른 쪽이 이름 교체(rename)로 쓴 내용은 덮인다(제자리 쓰기는 백업과 같은 inode 라 백업에 남는다) · commit.lock 은 이 도구의 commit·abort 끼리 막는다 / 업그레이드 = 모든 쓰기 주체가 공유하는 잠금
# ponytail: owner 는 협조적 가드 — 같은 env 값을 가진 실행끼리는 못 가르고 값을 맞추면 통과한다 / 업그레이드 = begin 이 발급한 토큰을 commit·abort 인자로 요구
# ponytail: 하드링크가 여럿인 파일은 mv 로 링크가 끊긴다(다른 이름은 옛 내용) / 업그레이드 = begin 에서 stat -f %l > 1 거부
# ponytail: begin 은 commit.lock 을 잡지 않는다 — 같은 owner 가 같은 초 안에 abort → begin 하면 잠금 전후 대조(owner·시작 시각)가 같아 못 가른다 / 업그레이드 = begin 이 발급한 토큰(위 owner 항목과 같은 업그레이드)
# ponytail: begin 뒤 원본이 지워지면 abort 가 상태를 못 찾는다 / 업그레이드 = 상태들의 target 파일로 역조회
set -u
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
ME=live-edit
IDCH='0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz._-'   # owner 허용 문자(로케일 범위 해석에 기대지 않게 나열)

die() { printf '%s: %s\n' "$ME" "$1" >&2; exit 1; }
usage() {
  cat >&2 <<'EOF'
사용법: live-edit.sh begin <파일> | commit <파일> | abort <파일>
  begin   사본을 만들고 사본 경로를 출력한다(편집은 사본에) · 읽기 제한 대상(settings 의 Read deny·ask 규칙)은 거부한다
  commit  begin 한 세션에서, 사본이 검사를 통과하고 원본이 begin 이후 그대로이면 원본을 백업한 뒤 교체한다
  abort   begin 한 세션에서, 사본과 상태를 지운다(원본 불변)
  begin 때와 CLAUDE_CODE_SESSION_ID 가 다르면 commit·abort 를 거부한다 — 내 편집이 확실할 때만 LIVE_EDIT_FORCE=1
EOF
  exit 2
}
sha() { local s; s=$(shasum -a 256 < "$1") || return 1; printf '%s' "${s%% *}"; }

# $1 = 경로 인자 → T(실파일 절대경로)·SBASE(상태 상위 디렉터리)·SD(상태 디렉터리). 상태 상위 디렉터리는 내 소유·700 일 때만 쓴다.
resolve() {
  [ -n "$1" ] || usage
  [ -e "$1" ] || die "파일 없음: $1"
  case $1 in /*) A=$1 ;; *) A=$PWD/$1 ;; esac   # 인자 경로의 절대형(심링크를 풀지 않음) — begin 의 읽기 제한 대조용
  T=$(realpath -- "$1") || die "실경로를 구할 수 없음: $1"
  { [ -f "$T" ] && [ ! -L "$T" ]; } || die "일반 파일이 아님: $T"
  local uid h
  uid=$(id -u) || die "사용자 id 를 구할 수 없음"
  SBASE="${TMPDIR:-/tmp}"; SBASE="${SBASE%/}/live-edit-$uid"
  mkdir -m 700 "$SBASE" 2>/dev/null
  { [ -d "$SBASE" ] && [ ! -L "$SBASE" ]; } || die "상태 디렉터리가 없거나 심링크임 — 쓰지 않는다: $SBASE"   # base-link-check
  [ "$(stat -f %u "$SBASE")" = "$uid" ] || die "상태 디렉터리 소유자가 내가 아님 — 쓰지 않는다: $SBASE"   # base-owner-check
  [ "$(stat -f %Lp "$SBASE")" = 700 ] || die "상태 디렉터리 권한이 700 이 아님 — 쓰지 않는다: $SBASE"
  h=$(printf '%s' "$T" | shasum -a 256) || die "경로 해시 실패: $T"
  SD="$SBASE/${h:0:12}"
}

# 상태의 owner·started 를 읽고 형식을 검사한다 → OW(빈 값 허용)·STE(started 값)·STD(표시용 시작 시각). 없거나 형식이 틀리면 1.
read_who() {
  local e
  { OW=$(cat "$SD/owner") && e=$(cat "$SD/started"); } 2>/dev/null || return 1
  case $OW in *[!$IDCH]*) return 1 ;; esac
  case $e in '' | *[!0123456789]*) return 1 ;; esac
  STD=$(date -r "$e" '+%Y-%m-%d %H:%M:%S') || return 1
  STE=$e
}

# commit·abort 공통 — 잠금을 잡고, 잠금 아래에서 진행 중인 편집의 상태가 이 실파일 것이고 지금 세션이 begin 한 것인지 확인한다.
#   begin 은 잠금을 잡지 않는다 — 잠금 전에 읽은 owner·started 와 잠금 아래에서 다시 읽은 값이 다르면 거부한다(그 사이 상태가 바뀐 것).
have_state() {
  { [ -d "$SD" ] && [ ! -L "$SD" ]; } || die "진행 중인 편집 없음 — 먼저 begin: $T"   # sd-link-check
  read_who || die "상태의 owner·시작 시각 값이 없거나 잘못됨 — 상태 디렉터리 확인: $SD"
  local ow0=$OW e0=$STE
  lock_state
  [ "$(cat "$SD/target" 2>/dev/null)" = "$T" ] || die "상태가 이 파일 것이 아님 — 상태 디렉터리 확인: $SD"   # target-check
  read_who || die "상태의 owner·시작 시각 값이 없거나 잘못됨 — 상태 디렉터리 확인: $SD"   # relock-read
  { [ "$OW" = "$ow0" ] && [ "$STE" = "$e0" ]; } \
    || die "잠금 전후로 상태의 owner·시작 시각이 다름 — 거부(원본·사본 불변) · 지금 상태 = owner ${OW:-빈 값}, 시작 $STD · 내가 begin 한 것이 아니면 손대지 말고 사용자에게 알린다: $T"   # relock-check
  local cur="${CLAUDE_CODE_SESSION_ID-}"
  [ "$OW" = "$cur" ] && return 0   # owner-check
  if [ "${LIVE_EDIT_FORCE-}" = 1 ]; then
    printf '%s: 경고: begin 때 owner(%s, 시작 %s)와 지금 CLAUDE_CODE_SESSION_ID(%s)가 다름 — LIVE_EDIT_FORCE=1 로 진행: %s\n' \
      "$ME" "${OW:-빈 값}" "$STD" "${cur:-빈 값}" "$T" >&2
    return 0
  fi
  die "begin 때 owner(${OW:-빈 값}, 시작 $STD)와 지금 CLAUDE_CODE_SESSION_ID(${cur:-빈 값})가 다름 — 거부. 내가 begin 한 것이 아니면 손대지 말고 사용자에게 알린다(내 편집이 확실할 때만 LIVE_EDIT_FORCE=1 로 우회): $T"
}

# commit·abort 상호 배제 — $SD/commit.lock 을 mkdir 로 잡고 그 안 pid 에 "PID 시각" 을 쓴다. 트랩은 mkdir 이 성공한 뒤에 걸어, 남이 잡은 잠금은 풀지 않는다.
lock_state() {
  LK="$SD/commit.lock"
  if ! mkdir -m 700 "$LK" 2>/dev/null; then
    [ -d "$LK" ] || die "잠금을 만들 수 없음 — 원본·사본 불변: $LK"
    local lp lt
    read -r lp lt _ 2>/dev/null < "$LK/pid"
    case ${lp-}${lt-} in '' | *[!0123456789]*)
      die "$(printf 'commit·abort 잠금이 있음(pid 기록 없음·읽을 수 없음) — 거부(원본·사본 불변): %s · 잠시 뒤 다시 실행, 같으면 사용자에게 알린다. 잡은 실행이 없음을 확인했을 때만 풀기 = rm -rf %s' "$LK" "$(sq "$LK")")" ;;
    esac
    die "$(printf 'commit·abort 잠금이 있음(잡은 실행 pid %s · 시각 %s) — 거부(원본·사본 불변): %s · 그 실행이 끝난 뒤 다시 실행. kill -0 %s 가 실패할 때만 풀기 = rm -rf %s' \
      "$lp" "$(date -r "$lt" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || printf '%s' "$lt")" "$LK" "$lp" "$(sq "$LK")")"
  fi
  trap 'rm -f -- "$LK/pid"; rmdir -- "$LK" 2>/dev/null' EXIT
  printf '%s %s\n' "$$" "$(date +%s)" > "$LK/pid" || die "잠금의 pid 를 쓸 수 없음 — 원본·사본 불변: $LK"
}

# 안내 명령에 넣는 값의 셸 인용 — 작은따옴표로 감싸고 안의 ' 는 '\'' 로(복사 실행 때 확장되지 않고 UTF-8 은 그대로 보인다).
#   제어 문자가 들면 printf %q(한 줄 유지). 짝 = githooks/pre-push 의 같은 이름 함수.
sq() {
  local r="'\\''"
  case $1 in *[[:cntrl:]]*) printf '%q' "$1" ;; *) printf "'%s'" "${1//\'/$r}" ;; esac
}

# $1 = 사본 → stderr 에 "사본을 상태 디렉터리 밖에 보존 → abort → begin → 재적용" 명령(sq 인용). 역할 = 원본(내용·권한) 변경 거부 뒤, 따라도 편집을 잃지 않는 다음 명령.
keep_guide() {
  local keep="$SBASE/keep-$(date +%Y%m%d-%H%M%S)-$$-${T##*/}"
  printf '%s: 내 변경을 살리려면 — 사본을 보존 경로로 cp 한 뒤 abort → begin → 새 사본에 변경 재적용 → commit:\n' "$ME" >&2
  printf '  cp -p %s %s\n  bash %s abort %s\n  bash %s begin %s\n' "$(sq "$1")" "$(sq "$keep")" "$(sq "$SELF")" "$(sq "$T")" "$(sq "$SELF")" "$(sq "$T")" >&2
}

# $1 = 실경로 → 배치 판정 층 이름(문자열 비교만). 목록 밖이면 직접 판정하라는 문구.
layer_of() {
  local h
  h=$(realpath -- "${HOME-}" 2>/dev/null) || h=${HOME-}
  case $1 in
    "$h/.claude/CLAUDE.md") printf '전역 규약' ;;
    "$h/.claude-team/rules-lite.md") printf '팀 좌석 규약' ;;
    "$h/.claude/hooks/"*) printf '전역 훅' ;;
    "$h/.claude/settings.json") printf '전역 settings' ;;
    "$h/.claude/agent-scaffold/"*) printf '스캐폴드' ;;
    *) printf '대조 목록 밖 — 층을 직접 판정' ;;
  esac
}

# settings 하나의 Read 규칙(permissions.deny·ask 의 "Read" · "Read(<패턴>)")을 "목록이름<TAB>괄호 안 패턴" 줄로 낸다(괄호 없는 Read = 빈 패턴).
#   최상위·permissions 가 객체가 아니거나 deny·ask 가 문자열 배열이 아니거나 Read 규칙에 제어 문자가 들었거나 괄호가 닫히지 않았으면 error(→ 판정 불가).
RULES_JQ='
  if type != "object" then error("최상위가 객체가 아님") else . end
  | (.permissions // {}) as $p
  | if ($p | type) != "object" then error("permissions 가 객체가 아님") else . end
  | ("deny", "ask") as $k
  | ($p[$k] // []) as $l
  | if ($l | type) != "array" or any($l[]; type != "string") then error("permissions.\($k) 가 문자열 배열이 아님") else . end
  | $l[] | select(. == "Read" or startswith("Read("))
  | if (explode | any(. < 32 or . == 127)) then error("제어 문자가 든 Read 규칙")
    elif . == "Read" then "\($k)\t"
    elif endswith(")") then "\($k)\t\(.[5:-1])"
    else error("괄호가 닫히지 않은 Read 규칙") end'

# $1 → NFC 로 맞춘 값(ASCII 뿐이면 그대로). 맞추지 못하면(python3 없음·UTF-8 아님) 1.
nfc() {
  case $1 in *[![:ascii:]]*) ;; *) printf '%s' "$1"; return 0 ;; esac
  python3 -I -c 'import sys, unicodedata; sys.stdout.write(unicodedata.normalize("NFC", sys.argv[1]))' "$1" 2>/dev/null
}

# $1 = 고정 앞부분(글자 그대로 — HOME·settings 디렉터리·/ 또는 빈 값) · $2 = 그 뒤 패턴 → 대상(TN·AN)을 덮을 수 있으면 0.
#   판정을 넓게 잡는다(덮을 수도 있으면 덮는다): case 패턴 대조라 * 가 / 도 넘고 대소문자를 가리지 않는다 · **/ 는 디렉터리 0개도 덮게 * 로 바꾼다 ·
#   패턴이 덮는 디렉터리 아래 파일도 덮는다(<패턴>/*) · 글롭 앞 고정 부분은 그 부모 디렉터리를 realpath 로 푼 자리와, 그 자신이 디렉터리(링크 포함)면 그 실경로도 본다 ·
#   NFC 로 맞춰 대조한다 · 글롭 뒤의 .. 와 realpath 로 풀지 못한 고정 부분의 .. 는 덮는 쪽으로 본다.
pmatch() {
  local base=$1 p=$2 lit g d alt= alt2= x r=1
  while :; do case $p in /*) p=${p#/} ;; *//*) p=${p%%//*}/${p#*//} ;; *) break ;; esac; done   # 앞자리·겹친 / 정리
  p=${p%/}
  p=$(nfc "$p") || return 0
  lit=${p%%[*?[\\]*}; g=${p#"$lit"}   # lit = 글롭·이스케이프 앞 고정 부분(case 에서 인용해 글자 그대로) · g = 나머지(글롭)
  lit=$(nfc "$base$lit") || return 0
  [ -n "$p" ] || lit=${lit%/}
  case /$g/ in */../*) return 0 ;; esac
  g=${g//\*\*\//*}
  d=${lit%/*}
  if [ -n "$d" ] && [ "$d" != "$lit" ] && [ -d "$d" ]; then alt=$(realpath -- "$d" 2>/dev/null) && alt=$(nfc "$alt${lit#"$d"}") || alt=; fi
  if [ -n "$lit" ] && [ -d "$lit" ]; then alt2=$(realpath -- "$lit" 2>/dev/null) && alt2=$(nfc "$alt2${lit##*[!/]}") || alt2=; fi   # 끝 / 는 살린다
  case /$lit/ in */../*) [ -n "$alt$alt2" ] || return 0 ;; esac
  shopt -s nocasematch
  for x in "$TN" "$AN"; do
    case $x in "$lit"$g | "$lit"$g/*) r=0 ;; esac
    if [ -n "$alt" ]; then case $x in "$alt"$g | "$alt"$g/*) r=0 ;; esac; fi
    if [ -n "$alt2" ]; then case $x in "$alt2"$g | "$alt2"$g/*) r=0 ;; esac; fi
  done
  shopt -u nocasematch
  return "$r"
}

# $1 = Read 규칙의 괄호 안 패턴 · $2 = 그 규칙을 읽은 settings 파일의 디렉터리 · $3 = 그 파일 실경로의 디렉터리 → 대상을 덮을 수 있으면 0.
#   ~/·~ → $HOME · // → 파일시스템 루트 · /p → $2·$3 아래, 그리고 어느 디렉터리 아래든 · ./p·p·../p → 어느 디렉터리 아래든(*/p — 앞의 ./·../ 는 걷는다).
#   앞뒤 공백이 있으면 걷은 꼴도 본다 · ! 로 시작하는 규칙(덮는 범위에서 빼는 규칙)은 대조하지 않는다.
rmatch() {
  local p=$1 q h=${HOME%/}
  q=${p#"${p%%[! ]*}"}; q=${q%"${q##*[! ]}"}
  if [ "$q" != "$p" ] && rmatch "$q" "$2" "$3"; then return 0; fi
  case $p in
    '!'*) return 1 ;;
    '') return 0 ;;
    '~') pmatch "$h" '' ;;
    '~/'*) pmatch "$h/" "${p#\~/}" ;;
    //*) pmatch / "${p#//}" ;;
    /*) pmatch "$2/" "${p#/}" || { [ "$3" != "$2" ] && pmatch "$3/" "${p#/}"; } || rmatch "${p#/}" "$2" "$3" ;;
    *) q=$p; while :; do case $q in ../*) q=${q#../} ;; ./*) q=${q#./} ;; *) break ;; esac; done
       pmatch '' "*/$q" ;;
  esac
}

# begin 전용 — 사본·상태를 만들기 전에 Read 규칙과 대조한다. 덮이면(또는 규칙을 읽지 못하면) stderr 에 사유·안내를 내고 exit 1.
#   규칙 출처 = $HOME/.claude/settings.json · CLAUDE_CONFIG_DIR 가 있으면 그 settings.json(절대경로만). 파일이 없으면 그 출처의 규칙 없음 —
#   단 없는 것인지 볼 수 없으면(가장 가까운 있는 상위 디렉터리에 탐색 권한이 없음) 거부하고, 끊긴 링크는 읽지 못함으로 본다.
#   규칙을 읽지 못하면 거부하되, 대상이 그 settings 파일 자신이면 그 출처의 대조 없이 진행한다(깨진 settings 를 고치는 길 — commit 이 JSON 을 검사한다).
# ponytail: 출처는 사용자 settings 뿐 — 관리형 settings·프로젝트 settings·--settings 파일의 Read 규칙은 보지 않는다 / 업그레이드 = 그 파일들을 출처 목록에 더한다
# ponytail: 이름으로 대조한다 — 하드링크(다른 이름의 같은 파일)는 못 가린다 / 업그레이드 = 위 하드링크 항목과 같이 begin 에서 stat -f %l > 1 거부
# ponytail: read_guard 와 cp 사이에 대상 자리가 바뀌면(같은 사용자의 경합) cp 가 바뀐 쪽을 복사한다 / 업그레이드 = cp 뒤 realpath·inode 재대조, 다르면 상태째 지우고 거부
read_guard() {
  local sf sd sr d rules kind pat ex
  # 두 출처 경로가 절대경로여야 아래 "가장 가까운 있는 상위 디렉터리" 반복이 / 에서 끝난다.
  case ${HOME-} in /*) ;; *) die "HOME 이 비었거나 절대경로가 아님 — 읽기 제한 규칙(settings 의 Read)을 대조할 수 없어 사본을 만들지 않는다: $T" ;; esac
  case ${CLAUDE_CONFIG_DIR-} in '' | /*) ;; *) die "CLAUDE_CONFIG_DIR 가 절대경로가 아님 — 읽기 제한 규칙의 출처를 정할 수 없어 사본을 만들지 않는다: $T" ;; esac
  { TN=$(nfc "$T") && AN=$(nfc "$A"); } || die "경로를 NFC 로 맞추지 못함(python3) — 읽기 제한 규칙을 대조할 수 없어 사본을 만들지 않는다: $T"
  for sf in "$HOME/.claude/settings.json" ${CLAUDE_CONFIG_DIR:+"$CLAUDE_CONFIG_DIR/settings.json"}; do
    if [ ! -e "$sf" ] && [ ! -L "$sf" ]; then
      d=${sf%/*}; while [ -n "$d" ] && [ ! -e "$d" ]; do d=${d%/*}; done
      [ -z "$d" ] || [ -x "$d" ] || die "settings 가 있는지 볼 수 없음(상위 디렉터리에 탐색 권한 없음: $d) — 읽기 제한 규칙을 대조할 수 없어 사본을 만들지 않는다: $T"
      continue
    fi
    command -v jq > /dev/null || die "jq 없음 — 읽기 제한 규칙(settings 의 Read)을 대조할 수 없어 사본을 만들지 않는다: $T"
    sd=${sf%/*}; sr=$(realpath -- "$sf" 2>/dev/null) && sr=${sr%/*} || sr=$sd
    # jq 의 오류 줄(사유)은 stderr 로 그대로 나간다.
    if ! rules=$(jq -r "$RULES_JQ" "$sf"); then
      if [ "$(realpath -- "$sf" 2>/dev/null)" = "$T" ]; then
        printf '%s: 경고: %s 의 Read 규칙을 읽지 못함(사유 = 바로 위 jq 오류) — 대상이 그 파일 자신이라 그 출처의 대조 없이 진행한다(commit 이 JSON 을 검사한다)\n' "$ME" "$sf" >&2
        continue
      fi
      die "읽기 제한 규칙을 대조할 수 없음(사유 = 바로 위 jq 오류) — 사본을 만들지 않는다: $T · settings 를 먼저 고친다(형식 확인 = jq empty $(sq "$sf") · 그 파일 자신은 begin 할 수 있다): $sf"
    fi
    while IFS=$'\t' read -r kind pat; do
      [ -n "$kind" ] || continue
      rmatch "$pat" "$sd" "$sr" || continue
      printf '%s: 읽기 제한 대상 — 사본을 만들지 않는다(사본은 임시 폴더라 이 규칙 밖에서 값이 읽힌다 · 대조는 넓게 잡는다) · 규칙 = %s 의 permissions.%s "Read%s": %s\n' \
        "$ME" "$sf" "$kind" "${pat:+($pat)}" "$T" >&2
      ex="printf '%s\\n' '<값>' >> $(sq "$T")"
      printf '%s: 값을 화면에 내지 않고 고친다 — 출력이 없는 셸 명령으로 원본을 직접 고치고(예: 줄 추가 = %s · 파일 끝에 줄바꿈이 없으면 형식을 %s 로), 그게 안 되면 사용자에게 직접 편집을 요청한다\n' \
        "$ME" "$ex" "'\\n%s\\n'" >&2
      if [ -d "$SD" ]; then
        printf '%s: 이 대상의 이전 begin 상태(값이 든 사본)가 남아 있음: %s — 내가 begin 한 것이면 지운다 = bash %s abort %s, 아니면 손대지 말고 사용자에게 알린다\n' \
          "$ME" "$SD" "$(sq "$SELF")" "$(sq "$T")" >&2
      fi
      exit 1
    done <<EOF_RULES
$rules
EOF_RULES
  done
}

cmd_begin() {
  local ow="${CLAUDE_CODE_SESSION_ID-}" w="$SD/edit-${T##*/}" s0 m
  read_guard
  case $ow in *[!$IDCH]*) die "CLAUDE_CODE_SESSION_ID 에 영숫자·._- 밖 문자가 있음 — 시작하지 않는다" ;; esac
  if ! mkdir -m 700 "$SD" 2>/dev/null; then
    if [ -e "$SD" ] || [ -L "$SD" ]; then
      read_who || { OW='읽을 수 없음'; STD='읽을 수 없음'; }
      die "진행 중인 편집 있음(시작 $STD · owner ${OW:-빈 값}) — 사본: $w · 내가 begin 한 것이면 그 사본을 이어 편집해 commit(abort 는 사본을 지운다 — 사본째 버릴 때만), 아니면 손대지 말고 사용자에게 알린다: $T"
    fi
    die "상태 디렉터리를 만들 수 없음: $SD"
  fi
  # 불변식: 상태 디렉터리와 대상 디렉터리의 st_dev 가 같다 — commit 의 mv 가 한 볼륨 안의 rename 이 되는 조건.
  [ "$(stat -f %d "$SD")" = "$(stat -f %d "${T%/*}")" ] \
    || { rm -rf -- "$SD"; die "상태 디렉터리가 대상과 다른 볼륨 — TMPDIR 를 대상과 같은 볼륨으로: $T"; }   # vol-check
  # 사본은 orig 에서 뜬다 — sha0(orig 의 해시)가 편집의 출발점과 정확히 같은 내용이다.
  { cp -p -- "$T" "$SD/orig" && cp -p -- "$SD/orig" "$w"; } || { rm -rf -- "$SD"; die "사본을 만들 수 없음: $T"; }
  # %Lp 는 앞자리 0 을 떨군다 — 세 자리 8진으로 맞춘다.
  { s0=$(sha "$SD/orig") && m=$(stat -f %Lp "$T") && m=$(printf '%03o' "0$m"); } \
    || { rm -rf -- "$SD"; die "해시·권한을 읽을 수 없음: $T"; }
  { printf '%s' "$T" > "$SD/target" && printf '%s' "$s0" > "$SD/sha0" && printf '%s' "$m" > "$SD/mode" \
      && printf '%s' "$ow" > "$SD/owner" && date +%s > "$SD/started"; } \
    || { rm -rf -- "$SD"; die "상태를 기록할 수 없음: $SD"; }
  printf '%s\n' "$w"
  printf '%s: 배치 판정 대상: %s (전역 규약·좌석 규약·훅·settings 등 — 그 층의 전파 규칙을 따를 것)\n' "$ME" "$T" >&2
  printf '%s: 층 = %s (대조: ~/.claude/CLAUDE.md · ~/.claude-team/rules-lite.md · ~/.claude/hooks/* · ~/.claude/settings.json · ~/.claude/agent-scaffold/*)\n' \
    "$ME" "$(layer_of "$T")" >&2
  printf '%s: 위 사본을 편집한 뒤 교체 = bash %s commit %s · 취소 = bash %s abort %s\n' "$ME" "$(sq "$SELF")" "$(sq "$T")" "$(sq "$SELF")" "$(sq "$T")" >&2
}

# $1 = 실파일, $2 = 사본 → bash -n 대상이면 0. .sh 이거나 shebang 인터프리터가 sh·bash 일 때(파이썬·노드 shebang 은 제외).
is_shell() {
  case $1 in *.sh) return 0 ;; esac
  local l a b c
  IFS= read -r l < "$2" || [ -n "$l" ] || return 1
  l=${l%$'\r'}   # CRLF 줄끝
  case $l in '#!'*) ;; *) return 1 ;; esac
  read -r a b c _ <<< "${l#??}"
  if [ "${a##*/}" = env ]; then
    if [ "$b" = -S ]; then a=$c; else a=$b; fi   # env -S bash …
  fi
  case ${a##*/} in sh|bash) return 0 ;; esac
  return 1
}

cmd_commit() {
  have_state
  local w="$SD/edit-${T##*/}" s0 m mn bak s1 lnerr df n
  { s0=$(cat "$SD/sha0") && m=$(cat "$SD/mode"); } 2>/dev/null || die "상태를 읽을 수 없음: $SD"
  case $s0 in *[!0123456789abcdef]*) s0= ;; esac
  [ "${#s0}" = 64 ] || die "상태의 해시 값이 잘못됨: $SD/sha0"
  case $m in [0-7][0-7][0-7]) ;; *) die "상태의 권한 값이 잘못됨: $m" ;; esac   # mode-check
  { [ -f "$w" ] && [ ! -L "$w" ]; } || die "사본이 없거나 일반 파일이 아님: $w"   # work-check
  { mn=$(stat -f %Lp "$T") && mn=$(printf '%03o' "0$mn"); } || die "원본 권한을 읽을 수 없음: $T"
  if [ "$mn" != "$m" ]; then   # perm-check
    printf '%s: begin 이후 원본 권한이 바뀜(%s → %s) — 교체하지 않는다(원본 불변), 사본은 남김: %s\n' "$ME" "$m" "$mn" "$w" >&2
    keep_guide "$w"; exit 1
  fi
  case $T in
    *.json)
      command -v jq > /dev/null || die "jq 없음 — JSON 검사를 못 해 교체하지 않는다(원본 불변): $T"
      # -s 로 최상위 값을 모두 모아 정확히 1개인지 본다(jq -e . 는 이어 붙인 객체 {..}{..} 를 통과시킨다).
      jq -es 'length == 1' "$w" > /dev/null \
        || die "JSON 검사 실패(최상위 값이 정확히 1개인 JSON 이 아님 — jq -es 'length == 1') — 교체하지 않는다(원본 불변), 사본: $w"
      ;;
  esac
  if is_shell "$T" "$w"; then
    bash -n "$w" || die "셸 문법 검사 실패(bash -n) — 교체하지 않는다(원본 불변), 사본: $w"
  fi
  bak="$T.bak-le-$(date +%Y%m%d-%H%M%S)"
  # 백업 = 원본의 하드링크(ln -n — 그 이름에 파일·링크가 있으면 실패하고 덮지 않는다). 앞의 이름 검사는 디렉터리 자리를 거른다(ln 은 디렉터리 인자 안에 링크를 만든다).
  if [ -e "$bak" ] || [ -L "$bak" ] || ! lnerr=$(ln -n -- "$T" "$bak" 2>&1); then   # bak-check
    if [ -e "$bak" ] || [ -L "$bak" ]; then die "백업 이름이 이미 있음 — 그 파일은 건드리지 않는다, 1초 뒤 다시 commit: $bak"; fi
    die "백업 실패(ln: ${lnerr:-출력 없음}) — 교체하지 않는다(원본 불변): $T"
  fi
  s1=$(sha "$bak") || { rm -f -- "$bak"; die "백업 해시 실패 — 교체하지 않는다(원본 불변): $T"; }
  if [ "$s1" != "$s0" ]; then   # sha-check
    rm -f -- "$bak"
    printf '%s: begin 이후 원본 내용이 바뀜 — 교체하지 않는다(원본 불변), 사본은 남김: %s\n' "$ME" "$w" >&2
    df="$SD/changed.diff"
    if [ -f "$SD/orig" ] && [ ! -L "$SD/orig" ] && { ( umask 077; diff -u "$SD/orig" "$T" > "$df" ); [ $? -le 1 ]; }; then   # diff-file
      n=$(sed '1,2d' "$df" | grep -c '^[-+]')
      printf '%s: begin 때 원본 → 지금 원본 차이(diff -u) = 바뀐 줄 %s · 내용은 파일에만(권한 600 · abort 가 상태와 함께 지운다): %s\n' "$ME" "$n" "$df" >&2
    else
      printf '%s: 차이 파일을 만들지 않음(begin 때 원본 사본 %s 가 일반 파일이 아니거나 diff 실패)\n' "$ME" "$SD/orig" >&2
    fi
    keep_guide "$w"; exit 1
  fi
  # 불변식: 교체된 원본의 권한 = begin 때 권한(mode). 사본 권한은 편집 뒤 달라져 있을 수 있어 mv 직전에 맞춘다(거부 분기에선 사본을 건드리지 않는다).
  chmod "$m" "$w" || { rm -f -- "$bak"; die "사본 권한 복원 실패 — 교체하지 않는다(원본 불변): $w"; }
  mv -f -- "$w" "$T" || die "교체 실패 — 백업: $bak, 사본: $w"
  printf '%s: 교체함 %s (백업 %s — 자동 삭제 안 함)\n' "$ME" "$T" "$bak"
  trap - EXIT   # 잠금은 상태 디렉터리와 함께 지운다
  rm -rf -- "$SD" || printf '%s: 경고: 교체는 끝났지만 상태 정리 실패 — 직접 지울 것: rm -rf %s\n' "$ME" "$(sq "$SD")" >&2   # cleanup-warn
}

cmd_abort() {
  have_state
  trap - EXIT   # 잠금은 상태 디렉터리와 함께 지운다
  rm -rf -- "$SD" || { rm -f -- "$LK/pid"; rmdir -- "$LK" 2>/dev/null; die "상태 삭제 실패: $SD"; }
  printf '%s: 취소함 — 사본·상태 삭제, 원본 불변: %s\n' "$ME" "$T"
}

[ $# -eq 2 ] || usage
case $1 in begin | commit | abort) ;; *) usage ;; esac
SELF=$(realpath -- "$0" 2>/dev/null) || SELF=$0
resolve "$2"
"cmd_$1"
