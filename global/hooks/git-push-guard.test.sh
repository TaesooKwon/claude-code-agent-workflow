#!/usr/bin/env bash
# git-push-guard.sh 계약 테스트 — 양성(차단)·음성(통과)·우회 형태를 stdin JSON 으로 태운다.
# 실행: bash ~/.claude/hooks/git-push-guard.test.sh
# ⚠️ 검사 대상 명령 문자열은 **이 파일 안에만** 둔다. Bash 도구 명령줄에 직접 적으면
#    레포의 커밋·푸시 계열 가드가 그 문자열을 보고 호출 자체를 막는다.
set -u

HOOK="${1:-$(cd "$(dirname "$0")" && pwd)/git-push-guard.sh}"   # 인자 = 다른 판(HEAD 사본 등)을 같은 표로 돌릴 때
CASES=()   # _check 로 돈 명령 — 아래 HEAD 차등 비교가 같은 입력으로 다시 돌린다
[ -f "$HOOK" ] || { echo "훅 파일 없음: $HOOK"; exit 2; }

run=0
passed=0

# 명령 문자열 → PreToolUse(Bash) stdin JSON (인용·이스케이프는 python3 json 에 맡긴다)
_payload() {
  python3 -c 'import json,sys
print(json.dumps({"session_id":"test","cwd":"/tmp","hook_event_name":"PreToolUse",
                  "tool_name":"Bash","tool_input":{"command":sys.argv[1]}}, ensure_ascii=False))' "$1"
}

# 훅 출력에서 permissionDecision 을 뽑는다(출력 없음 = 통과 = 빈 문자열)
_decision_of() {
  printf '%s' "$1" | python3 -c 'import json,sys
raw = sys.stdin.read().strip()
if not raw:
    print("")
else:
    try:
        print(json.load(__import__("io").StringIO(raw)).get("hookSpecificOutput", {}).get("permissionDecision", "?"))
    except Exception:
        print("?parse-error")'
}

# $1=기대(deny|allow) $2=설명 $3=명령문자열
_check() {
  local want="$1" desc="$2" cmd="$3" out rc got
  run=$((run + 1)); [ -n "${RELAXED:-}" ] || CASES+=("$cmd")
  out=$(_payload "$cmd" | bash "$HOOK" 2>/dev/null)
  rc=$?
  got=$(_decision_of "$out")
  [ -n "$got" ] || got="allow"
  if [ "$rc" -ne 0 ]; then
    printf 'FAIL  %-58s (exit=%s, 훅은 항상 0 이어야 한다)\n' "$desc" "$rc"
    return
  fi
  if [ -n "$out" ] && [ "$(printf '%s' "$out" | jq -s length 2>/dev/null)" != 1 ]; then
    printf 'FAIL  %-58s (출력이 JSON 1개가 아니다)\n' "$desc"
    return
  fi
  if [ "$got" = "$want" ]; then
    passed=$((passed + 1))
    printf 'ok    %-58s [%s]\n' "$desc" "$got"
  else
    printf 'FAIL  %-58s 기대=%s 실제=%s\n' "$desc" "$want" "$got"
  fi
}

# 오판 수리 케이스 — 종전 판이 deny 하던 입력을 의도해서 통과로 바꾼 것. 아래 HEAD 차등 비교(약화 0)의 대조군에 넣지 않는다
#   (넣으면 수리를 커밋하기 전의 대조가 이 케이스를 약화로 센다). 통과가 옳은 근거를 케이스 옆에 적는다.
_check_relaxed() { RELAXED=1; _check "$@"; RELAXED=; }

# 원시 stdin 을 그대로 넣는 경우(깨진 JSON 등)
_check_raw() {
  local want="$1" desc="$2" raw="$3" out rc got
  run=$((run + 1))
  out=$(printf '%s' "$raw" | bash "$HOOK" 2>/dev/null)
  rc=$?
  got=$(_decision_of "$out")
  [ -n "$got" ] || got="allow"
  if [ "$rc" -eq 0 ] && [ "$got" = "$want" ]; then
    passed=$((passed + 1))
    printf 'ok    %-58s [%s]\n' "$desc" "$got"
  else
    printf 'FAIL  %-58s 기대=%s 실제=%s(exit=%s)\n' "$desc" "$want" "$got" "$rc"
  fi
}

echo "== 양성(차단되어야 한다) =="
_check deny  "맨 푸시"                        'git push'
_check deny  "옵션·원격·브랜치 인자"          'git push origin main --force-with-lease'
_check deny  "&& 체인(cd 뒤)"                 'cd /tmp/example-repo && git push'
_check deny  "; 체인(다른 git 명령 뒤)"       'git status --short; git push origin HEAD'
_check deny  "--git-dir/--work-tree 변형"     'git --git-dir=/tmp/x/.git --work-tree=/tmp/x push'
_check deny  "-C 경로 변형"                   'git -C /tmp/x push --tags'
_check deny  "절대경로 호출"                  '/usr/bin/git push'
_check deny  "셸 래핑(sh -c)"                 'sh -c "git push"'
_check deny  "파이프 뒤"                      'echo hi | xargs -I{} git push'
_check deny  "우회 문구 스푸핑(인용문 안)"    'git push origin main; echo "ALLOW_GIT_PUSH=1 아님"'
# 2026-11-06 lib 판정식 이식 — 공백 든 따옴표 옵션 값·줄 잇기·\git(별칭 회피)
_check deny  "\\git(별칭 회피)"                 '\git push origin main'
_check deny  "줄 잇기(git \\⏎ push)"            "$(printf 'git \\\n%s origin main' push)"
_check deny  "-c 공백 든 따옴표 값(스트립 후에도 deny 유지 — 회귀 고정)" 'git -c user.name="A B" push'
_check deny  "-C 공백 든 따옴표 경로(스트립 후에도 deny 유지 — 회귀 고정)" 'git -C "/a b" push'
# 리뷰 지적(2026-11-06) — 순서 상호작용 고정: 따옴표 값 안 줄 잇기 · heredoc 뒤 줄 잇기
_check deny  "-c 따옴표 값 안 줄 잇기"          "$(printf 'git -c x=\"a \\\nb\" push')"
# 인용 스트립을 피하는 꼴(따옴표 값이 줄 잇기로 두 줄에 걸침) — 인라인 _GIT_OPTVAL 이 직접 판정한다(종전 식이면 allow)
_check deny  "-C 따옴표 경로 안 줄 잇기(스트립 회피 — _GIT_OPTVAL 판정)" "$(printf 'git -C \"/a \\\nb\" push')"
_check deny  "heredoc 뒤 줄 잇기 push"         "$(printf 'cat > f.md <<EOF\nx\nEOF\ngit \\\npush')"
_check deny  "섞인 인용 구분자(<<\"E\"OF) 뒤 push" "$(printf 'cat > f.md <<"E"OF\nx\nEOF\ngit push origin main')"
_check deny  "섞인 인용 구분자(<<E\"OF\") 뒤 push" "$(printf 'cat > f.md <<E"OF"\nx\nEOF\ngit push origin main')"

echo "== 음성(통과해야 한다) =="
_check allow "상태 조회"                      'git status --short'
_check allow "push 가 옵션 값으로만 등장"     'git log --grep=push --oneline -5'
_check allow "git 아닌 명령의 push 단어"      'npm run push-docs'
_check allow "무관한 빌드 명령"               'mvn test -pl CMS-Core -am'
# 2026-11-06 오탐 대조(lib 테스트와 같은 꼴) — 넓힌 판정이 이 꼴을 새로 막지 않는다
_check allow "-C 따옴표 경로 + 비푸시 && echo push" 'git -C "/a b" status && echo push'
_check allow "-c 따옴표 값 + log -- push"      'git -c x="a b" log -- push'
_check allow "echo 따옴표 push"                'echo "push"'
_check allow "git 아닌 명령의 줄 잇기"         "$(printf 'echo a \\\npush-docs')"
# 이 테스트를 Bash 도구로 돌리는 명령줄 자체가 막히면 안 된다(경로의 git-push 는 공백이 없어 비매칭)
_check allow "훅 자기 파일명이 든 실행 명령"  'bash __HOME__/.claude/hooks/git-push-guard.test.sh'
# 인용부 스트립(2026-09-18) — 읽기전용·안내문 명령이 막히던 오탐 3종. 처분 mechanizeSpec 의 git_strip_quoted 계약.
_check allow "인용문 검색(grep -rn)"          'grep -rn "git push" __HOME__/.claude/CLAUDE.md'
_check allow "안내문 출력(echo 작은따옴표)"   'echo '"'"'푸시는 사용자 전담 — git push 는 사용자가 칩니다'"'"''
# 커밋 명령 문자열은 조립해서 이 파일 안에 가둔다(파일 상단 ⚠️ 참조).
_GIT_BIN="git"
_check allow "커밋 메시지 안 문구"            "$_GIT_BIN commit -m \"가드 문서화: git push 는 사용자 전담\""

# 히어독 스트립(2026-09-18) — 문서·스크립트를 히어독으로 쓰는 명령이 본문 문구 때문에 막히던 오탐.
# 한 세션에서 3회 재현해 근본 수리했다(git_strip_heredoc). 본문의 실제 명령은 판정에서 빠지는 트레이드오프.
_check allow "문서 히어독 본문의 문구"        "$(printf 'cat > f.md <<EOF\n안내: %s 는 사용자 몫\nEOF' "$_GIT_BIN push")"
# ↓ python 은 싱크가 아니라 히어독 본문은 남는다. allow 인 이유는 뒤 단계의 따옴표 스트립(s='…' 안) — 기존 트레이드오프.
_check allow "파이썬 히어독 본문의 문구"      "$(printf "python3 - <<'PY'\ns='… %s …'\nPY" "$_GIT_BIN push")"
_check allow "들여쓴 히어독(<<-)"             "$(printf 'cat <<-EOF\n\t%s 금지\n\tEOF' "$_GIT_BIN push")"
_check allow "히어독 종료 뒤 무관 명령"       "$(printf 'cat > a.txt <<EOF\n%s\nEOF\necho done' "$_GIT_BIN push")"
_check deny  "인터프리터 히어독(본문=실행)"   "$(printf 'bash <<EOF\n%s\nEOF' "$_GIT_BIN push")"
_check deny  "히어독 밖의 실제 호출"          "$(printf 'cat > f.md <<EOF\n설명\nEOF\n%s origin main' "$_GIT_BIN push")"
# 2026-09-18 회귀 고정: here-string·따옴표 안 << 를 히어독 시작으로 오인해 다음 줄의 실제 호출을 삼키던 결함.
_check deny  "here-string 다음 줄의 호출"     "$(printf 'tr a-z A-Z <<<hi\n%s origin main' "$_GIT_BIN push")"
_check deny  "따옴표 안 << 다음 줄의 호출"    "$(printf 'grep -n "a << b" x.cpp\n%s origin main' "$_GIT_BIN push")"
_check deny  "인용된 <<TOKEN 다음 줄의 호출"  "$(printf 'echo "see <<NOTE"\n%s origin main' "$_GIT_BIN push")"
# 2026-09-18 허용 목록 재설계(G1): 본문을 실행하는 형태는 걷어내지 않는다 — 종전 금지 목록 판은 아래 3건을 allow 로 흘렸다.
_check deny  "cat <<EOF | bash 본문의 호출"   "$(printf 'cat <<EOF | bash\n%s origin main\nEOF' "$_GIT_BIN push")"
_check deny  "스크립트로 쓰고 실행"           "$(printf "cat <<'EOF' > p.sh\n%s origin main\nEOF\nbash p.sh" "$_GIT_BIN push")"
_check deny  "ssh host <<EOF 본문의 호출"     "$(printf 'ssh host <<EOF\n%s origin main\nEOF' "$_GIT_BIN push")"

echo "== 사본 드리프트(인라인 git_strip_heredoc = 킷 lib) =="
# 전역 훅은 레포 lib 를 source 할 수 없어 함수를 인라인 사본으로 둔다 — 사본이 갈라지면 층마다 계약이 달라진다.
# 대조 lib = 이 테스트 위치 기준 스캐폴드 lib(킷 global/hooks → 킷 global/agent-scaffold, 라이브 ~/.claude/hooks → ~/.claude/agent-scaffold), 없으면 $HOME 설치본
_kitlib="$(cd "$(dirname "$0")" && pwd)/../agent-scaffold/claude/hooks/lib/git-cmd.sh"; [ -f "$_kitlib" ] || _kitlib="$HOME/.claude/agent-scaffold/claude/hooks/lib/git-cmd.sh"
if [ -f "$_kitlib" ]; then
  _a=$(sed -n '/^git_strip_heredoc() {/,/^}/p' "$(dirname "$0")/git-push-guard.sh")
  _b=$(sed -n '/^git_strip_heredoc() {/,/^}/p' "$_kitlib")
  run=$((run + 1))
  if [ -n "$_a" ] && [ "$_a" = "$_b" ]; then passed=$((passed + 1)); echo "  ok    인라인 사본 = 킷 lib"
  else echo "  FAIL  인라인 사본이 킷 lib 와 다르다(또는 추출 실패) — 한쪽만 고쳤다"; fi
else
  echo "  (건너뜀 — 킷 lib 없음: $_kitlib)"
fi

echo "== 사본 드리프트(인라인 _GIT_OPTVAL·git_unfold_lines·git_has_subcommand = 킷 lib) =="
if [ -f "$_kitlib" ]; then
  _a=$( { grep '^_GIT_OPTVAL=' "$(dirname "$0")/git-push-guard.sh"; sed -n '/^git_unfold_lines() {/,/^}/p;/^git_has_subcommand() {/,/^}/p' "$(dirname "$0")/git-push-guard.sh"; } )
  _b=$( { grep '^_GIT_OPTVAL=' "$_kitlib"; sed -n '/^git_unfold_lines() {/,/^}/p;/^git_has_subcommand() {/,/^}/p' "$_kitlib"; } )
  run=$((run + 1))
  if [ -n "$_a" ] && [ "$_a" = "$_b" ]; then passed=$((passed + 1)); echo "  ok    인라인 판정 본문 = 킷 lib"
  else echo "  FAIL  인라인 판정 본문이 킷 lib 와 다르다(또는 추출 실패) — 한쪽만 고쳤다"; fi
else
  echo "  (건너뜀 — 킷 lib 없음: $_kitlib)"
fi

echo "== 선형 줄 잇기 펴기(2026-11-06) =="
_lsh=$(mktemp -d "${TMPDIR:-/tmp}/unfold-sed.XXXXXX") || exit 2
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s/log"\nexec /usr/bin/sed "$@"\n' "$_lsh" > "$_lsh/sed"; chmod +x "$_lsh/sed"; : > "$_lsh/log"
_unf_used() { grep -qF 'H;${x;s/' "$_lsh/log" && echo yes || echo no; }   # 선형 펴기 sed 스크립트가 불렸는가
PATH="$_lsh:$PATH" _check deny "선형 펴기: 줄 잇기 push"  "$(printf 'git \\\npush origin main')"
run=$((run + 1)); if [ "$(_unf_used)" = yes ]; then passed=$((passed + 1)); echo "ok    선형 펴기: 줄 잇기 있으면 sed 1회 경로"; else echo "FAIL  선형 펴기: 줄 잇기 있으면 sed 1회 경로"; fi
: > "$_lsh/log"; PATH="$_lsh:$PATH" _check deny "선형 펴기 대조: 줄 잇기 없는 push"  'git push origin main'
run=$((run + 1)); if [ "$(_unf_used)" = no ]; then passed=$((passed + 1)); echo "ok    선형 펴기: 줄 잇기 없으면 sed 를 부르지 않음"; else echo "FAIL  선형 펴기: 줄 잇기 없으면 sed 를 부르지 않음"; fi
rm -rf "$_lsh"

echo "== r2 리뷰: 채택·감지 =="
# 2026-11-06 r2 리뷰 — sed 결과 '채택'(센티널 있음)·'감지'(센티널 없음 → 종전 치환)·호출 1회를 가짜 sed 로 고정
_fsh=$(mktemp -d "${TMPDIR:-/tmp}/unfold-fake.XXXXXX") || exit 2
cat > "$_fsh/sed" <<'SHIM'
#!/bin/bash
# 가짜 sed — 선형 펴기 스크립트(H;${x;s/…)만 가로챈다: mode=adopt → payload+센티널 x, nosent → payload(센티널 없음, rc 0). 그 밖은 진짜 sed.
d=$(dirname "$0"); printf '%s\n' "$*" >> "$d/log"
case "$*" in *'H;${x;s/'*)
m=$(cat "$d/mode" 2>/dev/null)
if [ "$m" = adopt ]; then cat >/dev/null; printf '%sx\n' "$(cat "$d/payload")"; exit 0; fi
if [ "$m" = nosent ]; then cat >/dev/null; printf '%s\n' "$(cat "$d/payload")"; exit 0; fi ;;
esac
exec /usr/bin/sed "$@"
SHIM
chmod +x "$_fsh/sed"
_fake() { printf '%s' "$1" > "$_fsh/mode"; printf '%s' "$2" > "$_fsh/payload"; : > "$_fsh/log"; }
_fake_n() { grep -cF 'H;${x;s/' "$_fsh/log"; }   # 선형 펴기 sed 호출 수
_fake adopt 'git push origin main'; PATH="$_fsh:$PATH" _check deny "r2 펴기: 센티널 있는 sed 출력 채택(가짜 = push)" "$(printf 'git status \\\n-s')"
run=$((run + 1)); if [ "$(_fake_n)" = 1 ]; then passed=$((passed + 1)); echo "ok    r2 펴기: sed 호출 1회(채택)"; else echo "FAIL  r2 펴기: sed 호출 1회(채택) (호출 $(_fake_n)회)"; fi
_fake nosent 'git push origin main'; PATH="$_fsh:$PATH" _check allow "r2 펴기: 센티널 없으면 종전 치환(감지)" "$(printf 'git status \\\n-s')"
run=$((run + 1)); if [ "$(_fake_n)" = 1 ]; then passed=$((passed + 1)); echo "ok    r2 펴기: sed 호출 1회(감지)"; else echo "FAIL  r2 펴기: sed 호출 1회(감지) (호출 $(_fake_n)회)"; fi
rm -rf "$_fsh"

echo "== 우회(ALLOW_GIT_PUSH=1) =="
_check allow "줄머리 변수 대입"               'ALLOW_GIT_PUSH=1 git push origin main'
_check allow "&& 뒤 변수 대입"                'cd /tmp && ALLOW_GIT_PUSH=1 git push'
_check deny  "강제 -f 는 일반 허락으로 안 열림"   'ALLOW_GIT_PUSH=1 git push -f origin main'
_check deny  "강제 --force"                    'ALLOW_GIT_PUSH=1 git push --force origin main'
_check deny  "강제 --force-with-lease"         'ALLOW_GIT_PUSH=1 git push --force-with-lease origin main'
_check deny  "강제 축약 --forc"                'ALLOW_GIT_PUSH=1 git push --forc origin main'
_check deny  "강제 묶음 -uf"                   'ALLOW_GIT_PUSH=1 git push -uf origin main'
_check deny  "강제 +refspec"                   'ALLOW_GIT_PUSH=1 git push origin +main'
_check deny  "강제 -C 경유"                    'ALLOW_GIT_PUSH=1 git -C /r push -f'
_check allow "강제 + 강제 허락"                'ALLOW_GIT_PUSH=1 ALLOW_GIT_FORCE_PUSH=1 git push --force origin main'
_check deny  "강제 허락 스푸핑(인용문 안)"     'ALLOW_GIT_PUSH=1 git push -f origin main; echo "note ALLOW_GIT_FORCE_PUSH=1 here"'
_check deny  "강제 허락 스푸핑(주석 안)"       'ALLOW_GIT_PUSH=1 git push --force origin main  # ALLOW_GIT_FORCE_PUSH=1 '
_check deny  "허락 스푸핑: 인용 대입 값 속(홑)"   "M='note: ALLOW_GIT_PUSH=1 needed' git push origin main"
_check deny  "허락 스푸핑: 인용 대입 값 속(겹)"   'X="a ALLOW_GIT_PUSH=1 " git push origin main'
_check deny  "허락 스푸핑: 명령 치환 값 속"       'X=$(echo ALLOW_GIT_PUSH=1 ) git push origin main'
_check deny  "강제 허락 스푸핑: 인용 대입 값 속"  "ALLOW_GIT_PUSH=1 M='x ALLOW_GIT_FORCE_PUSH=1 ' git push -f"
_check deny  "허락 스푸핑: 셸 래퍼 + 인용 속 대입 연쇄" 'bash -c "true"; echo "a;B=1 ALLOW_GIT_PUSH=1 "; git push'
_check deny  "허락 스푸핑: 겹따옴표 속 \\\" 뒤 문구"  'X="a\" ALLOW_GIT_PUSH=1 " git push origin main'
_check deny  "허락 스푸핑: 여러 줄 인용 속 대입 꼴" "$(printf 'echo \"\nY=1 ALLOW_GIT_PUSH=1 x\"; git push')"
_check deny  "강제 허락은 일반 허락 바로 뒤만"     'ALLOW_GIT_FORCE_PUSH=1 ALLOW_GIT_PUSH=1 git push --force origin main'
_check allow "일반 -u 는 강제 아님"            'ALLOW_GIT_PUSH=1 git push -u origin main'
_check allow "--follow-tags 는 강제 아님"      'ALLOW_GIT_PUSH=1 git push --follow-tags origin main'
_check allow "따옴표 안 -f 는 판정 제외"        'ALLOW_GIT_PUSH=1 git push origin main -o "ci.skip -f"'
# 2026-12-17 오판 수리 — 다른 세그먼트의 --format·--fork-point 를 강제 표지로 읽어 허락 꼴 푸시를 거부했다.
# 통과가 옳은 근거: --for 뒤 철자가 force 에서 갈라져 접두 축약으로 --force 계열이 될 수 없고, 푸시 세그먼트에는 강제 표지가 없다.
_check_relaxed allow "다른 세그먼트 --format=값(오판 수리)"     'git log --format=%h a..b && ALLOW_GIT_PUSH=1 git push origin main'
_check_relaxed allow "다른 세그먼트 --format 값(오판 수리)"     'git log --format %h a..b; ALLOW_GIT_PUSH=1 git push origin main'
_check_relaxed allow "다른 세그먼트 --format 인용값(오판 수리)" "git branch --format='%(refname)'; ALLOW_GIT_PUSH=1 git push origin main"
_check_relaxed allow "다른 세그먼트 --fork-point(오판 수리)"    'git merge-base --fork-point main; ALLOW_GIT_PUSH=1 git push origin main'
# 좁힌 뒤에도 강제 표지로 남는 것 — force 철자 계열과 그 축약, 다른 세그먼트·셸 래퍼·위치 인자에 놓인 강제 토큰
_check deny  "강제 축약 --for"                  'ALLOW_GIT_PUSH=1 git push --for origin main'
_check deny  "강제 --force-if-includes"         'ALLOW_GIT_PUSH=1 git push --force-if-includes origin main'
_check deny  "강제 --force-with-lease=값"       'ALLOW_GIT_PUSH=1 git push --force-with-lease=main:abc origin main'
_check deny  "다른 세그먼트 --force 철자(엄격 유지)"   'rm --force x.tmp; ALLOW_GIT_PUSH=1 git push origin main'
_check deny  "다른 세그먼트 -f(엄격 유지)"             'rm -f x.tmp && ALLOW_GIT_PUSH=1 git push origin main'
_check deny  "다른 세그먼트 +토큰(엄격 유지)"          'date +%F; ALLOW_GIT_PUSH=1 git push origin main'
_check deny  "셸 래퍼 속 --force + 보이는 허락 푸시"    'ALLOW_GIT_PUSH=1 git push origin main; sh -c "git push --force origin main"'
_check deny  "위치 인자 경유 --force"                  'set -- --force ; ALLOW_GIT_PUSH=1 git push "$@" origin main'
_check deny  "푸시 세그먼트 안 --format=값(G-P 가 거부)" 'ALLOW_GIT_PUSH=1 git push --format=x origin main'

echo "== 허락 재확인 관문 G-P(2026-11-20) — 줄 단위 허락 식은 맞지만 푸시 세그먼트 머리의 대입이 아닌 것 =="
_check deny  "G-P 인용 속 '; ALLOW' (한 줄)"        'git commit -m "x; ALLOW_GIT_PUSH=1 y" && git push'
_check deny  "G-P 여러 줄 메시지 줄머리 꼴"          "$(printf 'git commit -m "fix: guard\n\nALLOW_GIT_PUSH=1 is now required" && git push origin main')"
_check deny  "G-P 주석 속 '; ALLOW'"               'git push origin main # ; ALLOW_GIT_PUSH=1 x'
_check deny  "G-P 다른 세그먼트 대입(이중 허락)"     'ALLOW_GIT_PUSH=1 ALLOW_GIT_FORCE_PUSH=1 true; git push -f origin main'
_check deny  "G-P 앞 푸시만 허락, 뒤 푸시 무허락"     'ALLOW_GIT_PUSH=1 git push origin main; git push origin --delete old'
_check deny  "G-P 일반 허락 --mirror"               'ALLOW_GIT_PUSH=1 git push --mirror origin'
_check deny  "G-P 일반 허락 --delete"               'ALLOW_GIT_PUSH=1 git push --delete origin main'
_check deny  "G-P 일반 허락 :ref"                   'ALLOW_GIT_PUSH=1 git push origin :main'
_check deny  "G-P 일반 허락 -d"                     'ALLOW_GIT_PUSH=1 git push -d origin main'
_check deny  "G-P 일반 허락 --prune"                'ALLOW_GIT_PUSH=1 git push --prune origin refs/heads/*:refs/heads/*'
_check deny  "G-P 일반 허락 인용 강제 토큰"          'ALLOW_GIT_PUSH=1 git push origin "+main"'
_check deny  "G-P 셸 래퍼 안 푸시(판정 불가)"        'ALLOW_GIT_PUSH=1 bash -c "git push origin main"'
echo "== 정상 허락 형태 고정 =="
_check allow "현재 브랜치 치환"                  'ALLOW_GIT_PUSH=1 git push origin "$(git branch --show-current)"'
_check allow "cd 뒤 -u"                          'cd sub && ALLOW_GIT_PUSH=1 git push -u origin feat'
_check deny  "다른 대입이 앞(기존 판정 유지)"      'GIT_SSH_COMMAND="ssh -i k" ALLOW_GIT_PUSH=1 git push origin main'
_check allow "두 푸시 각각 허락"                  'ALLOW_GIT_PUSH=1 git push origin main && ALLOW_GIT_PUSH=1 git push origin --tags'
_check allow "HEAD:refs/heads/x"                 'ALLOW_GIT_PUSH=1 git push origin HEAD:refs/heads/x'
_check allow "파이프 tail"                       'ALLOW_GIT_PUSH=1 git push -q origin main 2>&1 | tail -1'
_check allow "--force-with-lease 이중 허락"       'ALLOW_GIT_PUSH=1 ALLOW_GIT_FORCE_PUSH=1 git push --force-with-lease origin main'
_check allow "--delete 이중 허락"                'ALLOW_GIT_PUSH=1 ALLOW_GIT_FORCE_PUSH=1 git push origin --delete old'
_check allow "--mirror 이중 허락"                'ALLOW_GIT_PUSH=1 ALLOW_GIT_FORCE_PUSH=1 git push --mirror origin'
_check allow "ANSI-C 인용 인자"                  "ALLOW_GIT_PUSH=1 git push origin \$'main'"
_check allow "줄 잇기"                           "$(printf 'ALLOW_GIT_PUSH=1 git push \\\n  origin main')"
_check deny  "env 래퍼(기존 판정 유지)"           'env ALLOW_GIT_PUSH=1 git push origin main'
_check allow "히어독 커밋 뒤 허락 푸시"           "$(printf "git commit -F - <<'EOF'\nmsg\nEOF\nALLOW_GIT_PUSH=1 git push origin main")"
_check deny  "예약어 뒤 허락(기존 판정 유지)"             'for r in a b; do ALLOW_GIT_PUSH=1 git -C "$r" push origin main; done'

echo "== G-P 줄 단위 폴백(전체 파싱 실패 — 걷지 않은 히어독 본문의 아포스트로피) =="
_check allow "아포스트로피 히어독 커밋 + 허락 푸시"   "$(printf "git commit -F - <<'EOF'\nfix: don't break\nEOF\nALLOW_GIT_PUSH=1 git push origin main")"
_check deny  "폴백: 뒤 줄 무허락 푸시"               "$(printf "git commit -F - <<'EOF'\nfix: don't break\nEOF\nALLOW_GIT_PUSH=1 git push origin main\ngit push origin --delete old")"
_check deny  "폴백: 푸시 줄 자체가 파싱 실패"         "$(printf "git commit -F - <<'EOF'\nfix: don't break\nEOF\nALLOW_GIT_PUSH=1 git push origin \"main")"
_check allow "한계 고정: 보이는 푸시가 있으면 래퍼 안은 판정 밖" 'ALLOW_GIT_PUSH=1 git push origin main && bash -c "git push --mirror origin"'

echo "== N1(2026-12-17) — 정규식은 긴 전역옵션을 이름으로 가리지 않고, G-P 는 확정 경로의 push 후보만 푸시 세그먼트로 본다 =="
# 종전 판은 이름 목록 밖의 값 받는 긴 옵션 뒤 낱말을 서브커맨드로 읽어 아래 무허락 푸시를 통과시켰다
_check deny  "N1 --config-env 값 뒤 푸시"             'git --config-env zzz.k=ZZZ push origin main'
_check deny  "N1 --attr-source 값 뒤 푸시"            'git --attr-source HEAD push origin main'
_check deny  "N1 --shallow-file 값 뒤 푸시"           'git --shallow-file /tmp/x push origin main'
_check deny  "N1 모르는 긴 옵션 + 값 뒤 푸시"         'git --future-opt val push origin main'
_check deny  "N1 값 받는 옵션 둘 연속 뒤 푸시"        'git --attr-source HEAD --config-env zzz.k=ZZZ push origin main'
_check deny  "N1 값 뒤 플래그 뒤 푸시"                'git --shallow-file /tmp/x --no-pager push origin main'
_check deny  "N1 공백 든 인용값 뒤 푸시"              'git --attr-source "my tree" push origin main'
# 허락 꼴 — G-P 는 값 유무를 아는 전역옵션만 지난 push 후보 자리에서 검사하고, 모르는 대시 낱말을 지났으면 판정 불가로 거부한다
_check allow "N1 허락 + --attr-source 값 뒤"          'ALLOW_GIT_PUSH=1 git --attr-source HEAD push origin main'
_check deny  "N1 허락 + --config-env 값 뒤 --delete"  'ALLOW_GIT_PUSH=1 git --config-env zzz.k=ZZZ push origin --delete old'
_check deny  "N1 앞 푸시만 허락, 뒤 값옵션 뒤 푸시"   'ALLOW_GIT_PUSH=1 git push origin main; git --attr-source HEAD push origin other'
_check deny  "N1 허락 + --shallow-file 값 뒤 --force" 'ALLOW_GIT_PUSH=1 git --shallow-file /tmp/s push --force origin main'
_check allow "N1 이중 허락 + --config-env 값 뒤 --delete" 'ALLOW_GIT_PUSH=1 ALLOW_GIT_FORCE_PUSH=1 git --config-env k=v push origin --delete old'
# 푸시 아님
_check allow "N1 대조: --attr-source 값 뒤 status"    'git --attr-source HEAD status'
_check allow "N1 대조: --git-dir 값 뒤 log"           'git --git-dir /x/.git log --oneline'
_check allow "N1 목록: --no-pager stash push"          'git --no-pager stash push -m x'
_check allow "N1 목록: --no-pager log --grep push"     'git --no-pager log --grep push'
# 알고 받는 과차단 고정(훅의 git 서브커맨드 탐지 문단 ponytail) — 값 없는 플래그 허용 목록 밖의 긴 옵션 뒤 진짜 서브커맨드(stash)를
#   값으로도 읽어 그 뒤 push 를 푸시로 본다. 기대값은 현행 동작의 고정일 뿐 합격 판정이 아니다.
_check deny  "N1 알고 받는 과차단: --future-opt stash push" 'git --future-opt stash push -m x'
# 빈 붙임 값 — `--이름=` 은 값이 비어도 옵션 한 칸이다(정규식·G-P 둘 다)
_check deny  "N1 --namespace= 빈 값 뒤 푸시"           'git --namespace= push origin main'
_check deny  "N1 --attr-source= 빈 값 뒤 푸시"         'git --attr-source= push origin main'
_check deny  "N1 --exec-path= 빈 값 뒤 푸시"           'git --exec-path= push origin main'
_check allow "N1 허락 + --namespace= 빈 값 뒤"         'ALLOW_GIT_PUSH=1 git --namespace= push origin main'
_check deny  "N1 허락 + --attr-source= 빈 값 뒤 --delete" 'ALLOW_GIT_PUSH=1 git --attr-source= push origin --delete old'
# 독립 반증 R1 — 목록 플래그 뒤 비푸시 서브커맨드를 푸시 후보로 잡아 found 가 되면, 셸 래퍼 속 푸시의 판정 불가 거부가 사라졌다
_check deny  "N1 R1 stash push + sh -c 속 --delete"     'ALLOW_GIT_PUSH=1 git --no-pager stash push -m wip; sh -c "git push origin --delete old"'
_check deny  "N1 R1 log --grep push + 백틱 속 --delete" 'ALLOW_GIT_PUSH=1 git --no-pager log --grep push; `git push origin --delete old`'
_check deny  "N1 R1 stash push + bash -lc 속 푸시"      'ALLOW_GIT_PUSH=1 git --no-pager stash push -m wip; bash -lc "git push origin main"'
_check deny  "N1 R1 stash push + sh -c 속 :ref"         'ALLOW_GIT_PUSH=1 git --no-pager stash push -m wip; sh -c "git -C /r push origin :old"'
_check allow "N1 값 받는 옵션의 값이 그 낱말(값으로 읽는다)" 'ALLOW_GIT_PUSH=1 git --attr-source push push origin main'
_check deny  "N1 모르는 옵션 뒤 같은 낱말 둘(판정 불가)"     'ALLOW_GIT_PUSH=1 git --future-opt push push origin main'
# 독립 반증 R2 — 후보마다 재검사하면 제곱 시간이었다. 상한은 넉넉히(훅 timeout = 통과)
_big="ALLOW_GIT_PUSH=1 git $(printf -- '--a push %.0s' $(seq 4000)); git push origin --delete old"
_t0=$SECONDS
_check deny  "N1 R2 '--a push'×4000 뒤 무허락 --delete" "$_big"
run=$((run + 1)); _dt=$((SECONDS - _t0))
if [ "$_dt" -le 5 ]; then passed=$((passed + 1)); printf 'ok    %-58s [%ss]\n' "N1 R2 5초 안에 끝남" "$_dt"
else printf 'FAIL  %-58s %ss\n' "N1 R2 5초 안에 끝남" "$_dt"; fi

# 2026-12-17 리뷰 지적 — 값을 먹는지 모르는 긴 옵션(--version·--html-path·모르는 옵션) 뒤 인자 자리의 push 가 "보이는 푸시"로 읽히면 안 된다
_check deny  "미끼 후보: --version stash push + 래퍼 속 미러"   'ALLOW_GIT_PUSH=1 git --version stash push; bash -lc "git push --mirror origin"'
_check deny  "미끼 후보: --html-path log push + 래퍼 속 :ref"   'ALLOW_GIT_PUSH=1 git --html-path log push; sh -c "git push origin :old"'
_check deny  "미끼 후보: 모르는 옵션 stash push + 래퍼 속 삭제" 'ALLOW_GIT_PUSH=1 git --future-opt stash push -m wip; sh -c "git push origin --delete old"'
_check allow "값 받는 옵션(VALS) 뒤 허락 푸시는 통과"          'ALLOW_GIT_PUSH=1 git --config-env k=v push origin main'

# 델타 재리뷰 지적 — 한 글자 옵션·모르는 --이름=값 뒤 push 와 인자 자리의 git 낱말도 미끼 후보다(HEAD 판도 통과시키던 기존 구멍)
_check deny  "미끼 후보: -v push + 래퍼 속 삭제"              'ALLOW_GIT_PUSH=1 git -v push; sh -c "git push origin --delete old"'
_check deny  "미끼 후보: -h push + 래퍼 속 미러"              'ALLOW_GIT_PUSH=1 git -h push; bash -lc "git push --mirror origin"'
_check deny  "미끼 후보: --list-cmds=값 push + 래퍼 속 :ref"  'ALLOW_GIT_PUSH=1 git --list-cmds=main push; sh -c "git push origin :old"'
_check deny  "미끼 후보: 인자 자리 git push(echo) + 래퍼"      'ALLOW_GIT_PUSH=1 echo git push; sh -c "git push origin --delete old"'
_check deny  "미끼 후보: 인자 자리 git push(log) + 래퍼"       'ALLOW_GIT_PUSH=1 git log git push; bash -lc "git push --mirror origin"'
_check allow "확정 경로: -p 뒤 허락 푸시"                     'ALLOW_GIT_PUSH=1 git -p push origin main'
_check allow "확정 경로: --git-dir=값 뒤 허락 푸시"           'ALLOW_GIT_PUSH=1 git --git-dir=/x/.git push origin main'
_check allow "확정 경로: --exec-path=값 뒤 허락 푸시"         'ALLOW_GIT_PUSH=1 git --exec-path=/x push origin main'

# 2차 델타 재리뷰 지적 — 명령 자리가 아닌 git(앞붙이 명령 뒤) 푸시가 검사에서 빠지면 안 된다(명령 자리 한정 수리가 만든 회귀의 고정)
_check deny  "앞붙이 명령 뒤 둘째 푸시: timeout + 삭제"       'ALLOW_GIT_PUSH=1 git push origin main; timeout 60 git push origin --delete old'
_check deny  "앞붙이 명령 뒤 둘째 푸시: env + 무허락"         'ALLOW_GIT_PUSH=1 git push origin main && env git push backup main'
_check deny  "앞붙이 명령 뒤 둘째 푸시: nohup + 미러"         'ALLOW_GIT_PUSH=1 git push origin main; nohup git push --mirror origin'
_check deny  "과차단 고정: 앞붙이 명령 뒤 허락 푸시(판정 불가)" 'ALLOW_GIT_PUSH=1 timeout 60 git push origin main'
_check allow "명령 자리 git 의 경로 값에 든 git 낱말"         'ALLOW_GIT_PUSH=1 git -C /src/git push origin main'
# 시간 시험 — 관문 G-P 까지 가는 입력(앞 세그먼트에 허락 푸시)이고, 뒤 세그먼트의 git 낱말은 모두 마지막 push 낱말 뒤라 통과가 기대값이다
run=$((run + 1)); _big="ALLOW_GIT_PUSH=1 git push origin main; echo push $(printf 'git --a %.0s' $(seq 1 12000))"
_t0=$(date +%s); _o=$(_payload "$_big" | bash "$HOOK" 2>/dev/null); _t1=$(date +%s)
if [ -z "$_o" ] && [ $((_t1 - _t0)) -le 5 ]; then passed=$((passed + 1)); printf 'ok    %-58s [allow · %ss]\n' "인자 자리 git 낱말 1만2천 개 — 관문 통과 · 5초 안" "$((_t1 - _t0))"
else printf 'FAIL  %-58s 판정=%s · %ss\n' "인자 자리 git 낱말 1만2천 개 — 관문 통과 · 5초 안" "$(_decision_of "$_o")" "$((_t1 - _t0))"; fi

echo "== G-P 관문 실패 주입 — 관문이 실패하면 허락하지 않는다 =="
_TD=$(mktemp -d)
sed "s/^  CMD=\"\$1\" python3 -I - <<'PY'\$/  CMD=\"\$1\" python3 -I -c 'raise SystemExit(3)' <<'PY'/" "$HOOK" > "$_TD/inj.sh"
run=$((run + 1))
if cmp -s "$HOOK" "$_TD/inj.sh"; then
  printf 'FAIL  %-58s\n' "주입 지점(gate_allow 의 python3 호출 줄)이 없다"
else
  _o=$(_payload 'ALLOW_GIT_PUSH=1 git push origin main' | bash "$_TD/inj.sh" 2>/dev/null)
  if [ "$(_decision_of "$_o")" = deny ] && [ "$(printf '%s' "$_o" | jq -s length)" = 1 ]; then
    passed=$((passed + 1)); printf 'ok    %-58s [deny]\n' "관문 python 실패 → deny(JSON 1개)"
  else
    printf 'FAIL  %-58s 실제=%s\n' "관문 python 실패 → deny" "$(_decision_of "$_o")"
  fi
fi

echo "== HEAD 판과 차등 비교 — HEAD 가 deny 한 입력은 이 판도 deny(약화 0) =="
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
if [ -n "$_root" ] && git -C "$_root" show "${BASE_REF:-HEAD}:global/hooks/git-push-guard.sh" > "$_TD/head.sh" 2>/dev/null; then
  run=$((run + 1)); _weak=0
  for c in "${CASES[@]}"; do
    [ "$(_decision_of "$(_payload "$c" | bash "$_TD/head.sh" 2>/dev/null)")" = deny ] || continue
    [ "$(_decision_of "$(_payload "$c" | bash "$HOOK" 2>/dev/null)")" = deny ] && continue
    _weak=$((_weak + 1)); printf '      약화: %s\n' "$c"
  done
  if [ "$_weak" -eq 0 ]; then passed=$((passed + 1)); printf 'ok    %-58s [%s건 대조]\n' "HEAD deny ⊆ 이 판 deny" "${#CASES[@]}"
  else printf 'FAIL  %-58s 약화=%s\n' "HEAD deny ⊆ 이 판 deny" "$_weak"; fi
else
  echo "(차등 비교 건너뜀 — 킷 git 작업 트리 밖이거나 ${BASE_REF:-HEAD} 에 파일 없음)"
fi
rm -rf "$_TD"

echo "== 거부 문구 =="
# 문구 속 큰따옴표가 화면에 남는가 — 큰따옴표 문자열 안에서 이스케이프가 빠지면 셸이 그 따옴표를 지운다
run=$((run + 1))
_r=$(_payload 'git push' | bash "$HOOK" 2>/dev/null | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null)
case "$_r" in
  *"'…'·\"…\""*'sh -c "…"'*) passed=$((passed + 1)); printf 'ok    %-58s\n' "거부 문구에 큰따옴표가 남는다" ;;
  *) printf 'FAIL  %-58s\n' "거부 문구에 큰따옴표가 남는다" ;;
esac
# 강제 판정의 거부 문구가 읽은 토큰을 보여 준다 — 다른 세그먼트의 토큰으로 걸렸을 때 문구가 원인을 가리키게(2026-12-17)
# $1=설명 $2=기대 토큰 $3=명령문자열
_force_tok_shown() {
  local r
  run=$((run + 1))
  r=$(_payload "$3" | bash "$HOOK" 2>/dev/null | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null)
  case "$r" in
    *"강제 표지로 읽은 토큰: $2"$'\n'*) passed=$((passed + 1)); printf 'ok    %-58s\n' "$1" ;;
    *) printf 'FAIL  %-58s\n' "$1" ;;
  esac
}
_force_tok_shown "강제 거부 문구: 다른 세그먼트 토큰 -f"      '-f'      'rm -f x.tmp && ALLOW_GIT_PUSH=1 git push origin main'
_force_tok_shown "강제 거부 문구: 푸시 세그먼트 토큰 --force" '--force' 'ALLOW_GIT_PUSH=1 git push --force origin main'
_force_tok_shown "강제 거부 문구: 다른 세그먼트 +토큰"        '+%F'     'date +%F && ALLOW_GIT_PUSH=1 git push origin main'

echo "== 입력 방어 =="
_check_raw allow "깨진 JSON"                  'not a json at all'
_check_raw allow "빈 stdin"                   ''
_check      allow "빈 명령"                   ''

echo
echo "Tests run: $run, Passed: $passed"
[ "$run" -eq "$passed" ] || exit 1
