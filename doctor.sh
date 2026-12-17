#!/usr/bin/env bash
# doctor.sh — 전역 에이전트 레이어 건강검진. 새 머신 셋업 후, 또는 "요즘 훅이 안 도는데?"
# 싶을 때 아무 때나 실행. 의존 프로그램·훅 설치/등록·경로 드리프트·스캐폴드·maven 레포를 점검.
# 종료코드: 문제 있으면 1.
set -u
DEST="$HOME/.claude"
KIT_DIR="$(cd "$(dirname "$0")" && pwd)"
# machine.env 있으면 로드(MAVEN_REPO 등 머신고유값 반영). 없어도 진행.
[ -f "$KIT_DIR/machine.env" ] && . "$KIT_DIR/machine.env" || true
# 짝 = bootstrap-machine.sh 의 AGENT_REPOS 기본값(설치가 넣는 값과 대조해야 하므로 바꾸면 함께 바꾼다).
: "${AGENT_REPOS:=(machine.env 의 AGENT_REPOS 미설정 — 대상 레포를 채운다)}"
# 자유 텍스트라 sed 치환 특수문자(& # | \)를 이스케이프해 둔다.
AGENT_REPOS_SED="$(printf '%s' "$AGENT_REPOS" | sed 's/[&#|\\]/\\&/g')"
FAIL=0
ok()   { printf '  ✓ %s\n' "$*"; }
warn() { printf '  ⚠ %s\n' "$*"; }
bad()  { printf '  ✗ %s\n' "$*"; FAIL=1; }

echo "=== [1] 의존 프로그램 ==="
for c in jq python3 git; do command -v "$c" >/dev/null 2>&1 && ok "$c ($(command -v $c))" || bad "$c 없음 (필수)"; done
for c in node mvn; do command -v "$c" >/dev/null 2>&1 && ok "$c ($(command -v $c))" || warn "$c 없음 (JVM/statusline 필요 시)"; done

echo "=== [2] 전역 자산 설치 ==="
for p in CLAUDE.md settings.json hooks skills/harness skills/bootstrap-project skills/playwright-verify agent-scaffold; do
  [ -e "$DEST/$p" ] && ok "~/.claude/$p" || bad "~/.claude/$p 없음 (bootstrap-machine.sh 실행?)"
done

echo "=== [3] 훅 설치·실행권한 ==="
for h in closed-loop-history.sh convention-gate.sh history-rotate-check.sh; do
  f="$DEST/hooks/$h"
  if [ -f "$f" ]; then [ -x "$f" ] && ok "$h (+x)" || bad "$h 실행권한 없음 (chmod +x)"; else bad "$h 미설치"; fi
done

echo "=== [4] Stop 훅 등록(settings.json) ==="
# 킷의 핵심 강제층이라 미등록 = 실패(경고 아님) — "doctor는 괜찮다는데 훅이 죽어있음"을 차단.
if [ -f "$DEST/settings.json" ] && command -v jq >/dev/null 2>&1; then
  reg="$(jq -r '[.hooks.Stop[]?.hooks[]?.command] | join(" ")' "$DEST/settings.json" 2>/dev/null)"
  for h in closed-loop-history convention-gate history-rotate-check; do
    printf '%s' "$reg" | grep -q "$h" && ok "Stop 등록: $h" || bad "Stop 미등록: $h (bootstrap-machine.sh 재실행 → settings.json hooks.Stop 을 킷 것으로 교체 — 라이브에만 있는 Stop 원소는 사라진다, 백업 .bak-<시각>)"
  done
elif [ ! -f "$DEST/settings.json" ]; then bad "settings.json 없음 — bootstrap-machine.sh 실행 필요"
else warn "jq 없음 — Stop 등록 확인 불가"; fi

echo "=== [5] 경로 드리프트(하드코딩 vs 실제) ==="
# 파일 "내용"에서 절대 홈경로를 뽑아 현재 홈과 다른 게 있으면 경고(파일명이 아니라 라인 검사).
# mac(/Users)·linux(/home) 양쪽 커버. 현재 홈으로 시작하지 않는 홈경로 = 드리프트.
# 테스트(*.test.sh)는 남의 홈 경로를 픽스처로 일부러 쓰므로 뺀다. 백업(*.bak* — 시험 백업 *.test.sh.bak-* 포함)도 뺀다.
drift="$(grep -rhoE --exclude='*.log' --exclude='*.test.sh' --exclude='*.bak*' "(/Users|/home)/[^/\"' ]+" "$DEST/hooks" "$DEST/settings.json" 2>/dev/null | sort -u | grep -v "^$HOME$" || true)"
# $HOME 자체(예 /Users/me)로 시작하는 경로는 정상 → 그 접두를 가진 라인 제거 후 남는 게 있으면 드리프트.
drift="$(printf '%s\n' "$drift" | grep -vE "^${HOME}(/|$)" | grep -E '.' || true)"
if [ -n "$drift" ]; then warn "훅/settings 내용에 현재 홈($HOME)과 다른 절대경로 잔존: $(printf '%s' "$drift" | tr '\n' ' ') — 재-bootstrap 필요"; else ok "홈 경로 정합"; fi
# 머신 토큰 잔존 — 치환이 빠진 설치본은 경로가 `__HOME__/…` 로 남아 훅·스킬이 조용히 무기능이 된다.
# 토큰 목록 = bootstrap-machine.sh 의 sed 치환 대상(허용 목록 — 새 토큰을 더하면 여기도 더한다).
# 테스트(*.test.sh)는 토큰을 픽스처로 일부러 쓰므로 뺀다. 백업(.bak-*)·로그도 뺀다.
tok="$(grep -rlE --exclude='*.test.sh' --exclude='*.bak*' --exclude='*.log' '__(HOME|PROJECTS_DIR|STRICT_PROJECT|MAVEN_REPO|AGENT_REPOS)__' \
  "$DEST/hooks" "$DEST/skills" "$DEST/agent-scaffold" "$DEST/agents" "$DEST/CLAUDE.md" "$DEST/settings.json" 2>/dev/null || true)"
if [ -n "$tok" ]; then warn "미치환 머신 토큰 잔존 $(printf '%s\n' "$tok" | grep -c .)개 파일: $(printf '%s' "$tok" | head -5 | tr '\n' ' ') — machine.env 확인 후 bootstrap-machine.sh 재실행"; else ok "머신 토큰 치환 정합"; fi
# statusline node 경로 유효성(있으면)
node_ref="$(jq -r '.statusLine.command // empty' "$DEST/settings.json" 2>/dev/null | grep -oE '/[^" ]+/bin/node' | head -1 || true)"
if [ -n "$node_ref" ]; then [ -x "$node_ref" ] && ok "statusline node 경로 유효($node_ref)" || warn "statusline node 경로 무효($node_ref) — 실제 node=$(command -v node 2>/dev/null || echo 없음)"; fi

echo "=== [5b] settings.json 키 드리프트(라이브 vs 킷 템플릿) ==="
# 라이브 settings.json 의 top-level 키가 킷 템플릿에 다 있는지 = "새 설정 켰는데 킷에 역반영 안 함" 조기 경보.
# statusLine·enabledPlugins·extraKnownMarketplaces 는 절대경로/플러그인 고유라 의도적 제외(SETUP §7, 재설치로 재현 — 템플릿의 enabledPlugins 는 @builtin 끄기만 담는다).
# autoMode 는 레포 경로가 박힌 레포 전용 허용 규칙이라 의도적 제외.
TMPL="$KIT_DIR/global/settings.json.template"
# 킷 제외 훅(kit-drift-exclude.txt 의 hooks/<파일명> 줄) — 등록 집합·역방향 대조에서 뺀다.
HEXCL="$(grep -oE '^hooks/[^[:space:]]+' "$KIT_DIR/kit-drift-exclude.txt" 2>/dev/null | sed 's#^hooks/##' || true)"
if [ -f "$DEST/settings.json" ] && [ -f "$TMPL" ] && command -v jq >/dev/null 2>&1; then
  EXCL=' statusLine enabledPlugins extraKnownMarketplaces model autoMode '
  tmplkeys="$(jq -r 'keys[]' "$TMPL" 2>/dev/null)"
  missing=''
  for k in $(jq -r 'keys[]' "$DEST/settings.json" 2>/dev/null); do
    printf '%s\n' "$tmplkeys" | grep -qx "$k" && continue
    case "$EXCL" in *" $k "*) continue;; esac
    missing="$missing $k"
  done
  if [ -n "$missing" ]; then warn "라이브 settings.json 키가 킷 템플릿에 없음:$missing — 이식 대상이면 global/settings.json.template 에 반영(시크릿/회사식별자는 플레이스홀더로)"; else ok "settings.json 키 정합(플러그인 클러스터 제외 전부 템플릿 반영)"; fi
  # 이벤트별 등록 훅 "집합" 대조 — 라이브에서 훅을 해제/추가하고 킷 템플릿에 미반영하는 드리프트 조기 경보
  # (실례 2026-08-13: rules-size-check 해제 같은 변경이 한쪽에만 남는 것을 잡는다).
  # 파일명 = command 의 마지막 '/' 뒤에서 끝의 따옴표·공백 등 비이름 문자를 뗀 것(`node "/x/a.js"` → a.js).
  # 훅 파일 확장자(.sh·.py·.js·.mjs)로 끝나는 이름만 센다 — 외부 앱이 넣은 인라인 셸 명령(파일 없음)은 등록 훅이 아니다.
  hx="$(printf '%s\n' "$HEXCL" | jq -R . | jq -sc 'map(select(length > 0))')"
  for ev in Stop PreToolUse PostToolUse SessionStart; do
    lv="$(jq -r --arg e "$ev" --argjson x "$hx" '[.hooks[$e][]?.hooks[]?.command] | map(split("/")|last|sub("[^A-Za-z0-9._-]+$";"")) | map(select(test("\\.(sh|py|js|mjs)$"))) | map(select(. as $n | $x | index($n) | not)) | sort | join(",")' "$DEST/settings.json" 2>/dev/null)"
    tv="$(jq -r --arg e "$ev" --argjson x "$hx" '[.hooks[$e][]?.hooks[]?.command] | map(split("/")|last|sub("[^A-Za-z0-9._-]+$";"")) | map(select(test("\\.(sh|py|js|mjs)$"))) | map(select(. as $n | $x | index($n) | not)) | sort | join(",")' "$TMPL" 2>/dev/null)"
    [ "$lv" = "$tv" ] && ok "hooks.$ev 등록 집합 정합(${lv:-등록없음})" || warn "hooks.$ev 등록 집합 드리프트 — 라이브[${lv:-없음}] vs 킷[${tv:-없음}] (수동 판정 후 동기)"
  done
else warn "settings.json/템플릿/jq 없음 — 키 드리프트 확인 불가"; fi

echo "=== [5c] 내용 드리프트(라이브 vs 킷 사본, 토큰 치환 후 대조) ==="
# 규약 N벌 수동 동기의 기계 보완(0719 보류 → 2026-08-13 실드리프트 5건 재발로 추가). 방향 중립 "경고" —
# 어느 쪽이 신형인지는 사람이 판정한다(자동 덮어쓰기 금지 — 드리프트는 양방향, 형제/라이브에서 자란 자산을 지울 수 있다).
# CLAUDE.md 와 rules-rationale/ 은 스크럽 변종(METHOD §9 — 회사·프로젝트명 제거)이라 제외, bin/ 은 설치처가 ~/.local/bin 이라 제외.
# 텍스트는 머신 토큰(__HOME__ 등) 치환 후, 바이너리는 그대로 cmp.
# 차이가 나도 kit-drift-exclude.txt 의 `content/<rel>/<경로> <킷 md5> <라이브 md5>` 지문과 두 해시가 다 같으면 의도된 차이로 뺀다
#   (스크럽 변종 — 레포 고유 자리표시자·실명 차이는 machine.env 로 치환할 수 없다). 해시를 못 구하면 빼지 않는다.
CEXCL="$(grep -E '^content/[^[:space:]]+ [0-9a-f]{32} [0-9a-f]{32}$' "$KIT_DIR/kit-drift-exclude.txt" 2>/dev/null || true)"
_md5() { md5 -q "$1" 2>/dev/null || md5sum < "$1" 2>/dev/null | cut -d' ' -f1; }
drift_fp=''
_cdrift() { # $1 = <rel>/<경로> $2 = 킷 파일 $3 = 라이브 파일 — 등록 지문이 아니면 드리프트로 싣고 지문 후보를 모은다
  local kh lh
  kh="$(_md5 "$2")"; lh="$(_md5 "$3")"
  if [ "${#kh}" = 32 ] && [ "${#lh}" = 32 ]; then
    printf '%s\n' "$CEXCL" | grep -qxF "content/$1 $kh $lh" && return 0
    drift_fp="$drift_fp
content/$1 $kh $lh" # 들여쓰지 않는다 — 출력 줄을 그대로 등록하면 CEXCL 정규식(^content/)에 맞게
    # ponytail: 경로에 공백이 있으면 CEXCL 의 [^[:space:]]+ 에 걸려 등록해도 무효(드리프트로 계속 보고 — 안전 쪽) / 업그레이드 = 탭 구분 형식
  fi
  drift_list="$drift_list $1"
}
drift_list=''; dchecked=0
for rel in hooks agent-scaffold skills agents; do
  src="$KIT_DIR/global/$rel"; [ -d "$src" ] || continue
  while IFS= read -r kf; do
    rp="${kf#"$src"/}"; lf="$DEST/$rel/$rp"; dchecked=$((dchecked+1))
    if [ ! -f "$lf" ]; then drift_list="$drift_list $rel/$rp(라이브없음)"; continue; fi
    if grep -Iq . "$kf" 2>/dev/null; then
      LC_ALL=C sed -e "s|__HOME__|$HOME|g" -e "s|__PROJECTS_DIR__|${PROJECTS_DIR:-}|g" \
        -e "s|__STRICT_PROJECT__|${STRICT_PROJECT:-}|g" \
        -e "s|__AGENT_REPOS__|$AGENT_REPOS_SED|g" "$kf" \
        | cmp -s - "$lf" || _cdrift "$rel/$rp" "$kf" "$lf"
    else
      cmp -s "$kf" "$lf" || _cdrift "$rel/$rp" "$kf" "$lf"
    fi
  done < <(find "$src" -type f ! -name '*.bak*' ! -name '.DS_Store' ! -path '*/node_modules/*')
done
# 역방향: 라이브에서 자란 전역 훅이 킷에 없음(2026-08-03 실사고 방향 — code-review-marker 류)
for lf in "$DEST"/hooks/*.sh; do
  [ -f "$lf" ] || continue
  printf '%s\n' "$HEXCL" | grep -qxF "$(basename "$lf")" && continue
  [ -f "$KIT_DIR/global/hooks/$(basename "$lf")" ] || drift_list="$drift_list hooks/$(basename "$lf")(킷없음)"
done
# 역방향(스킬): 킷이 관리하는 스킬 폴더(킷 global/skills/<이름>) 안에서 라이브에만 있는 파일 — 라이브에서 자란 테스트·자료가
#   킷에 안 올라간 방향. 킷에 없는 스킬 폴더(개인·플러그인 스킬)는 대상이 아니다.
#   제외 = kit-drift-exclude.txt 의 skills/<경로> 줄(완전일치, '/' 로 끝나면 그 아래 전부) · *.bak* · .DS_Store · __pycache__ · node_modules.
SEXCL="$(grep -oE '^skills/[^[:space:]]+' "$KIT_DIR/kit-drift-exclude.txt" 2>/dev/null || true)"
_sexcl() { # $1 = skills/<상대경로> → 0 이면 제외
  local e
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    case "$e" in */) case "$1" in "$e"*) return 0;; esac;; *) [ "$1" = "$e" ] && return 0;; esac
  done <<EOF_SEXCL
$SEXCL
EOF_SEXCL
  return 1
}
for kd in "$KIT_DIR"/global/skills/*/; do
  sk="$(basename "$kd")"; [ -d "$DEST/skills/$sk" ] || continue
  while IFS= read -r lf; do
    rp="skills/${lf#"$DEST/skills/"}"
    _sexcl "$rp" && continue
    [ -f "$KIT_DIR/global/$rp" ] || drift_list="$drift_list $rp(킷없음)"
  done < <(find "$DEST/skills/$sk" -type f ! -name '*.bak*' ! -name '.DS_Store' ! -path '*/__pycache__/*' ! -path '*/node_modules/*')
done
if [ -n "$drift_list" ]; then
  warn "라이브↔킷 드리프트(수동 판정·동기 필요):$drift_list"
  [ -n "$drift_fp" ] && printf '    스크럽 등 의도된 차이뿐인 파일은 사용자 승인 후 아래 지문 줄을 kit-drift-exclude.txt 에 등록(한쪽이 바뀌면 다시 보고):%s\n' "$drift_fp"
else ok "내용 드리프트 없음(${dchecked}파일 대조)"; fi

echo "=== [5d] 팀 좌석+Paseo 모듈(선택 — 좌석 폴더가 있거나 모듈 훅이 등록됐을 때만) ==="
# 읽기 전용: 아무 파일도 쓰지 않는다(경고만, FAIL 불변). 설치 절차 = global/modules/team-seat/INSTALL.md(공개 스냅샷에는 모듈 미포함 → 아래 "건너뜀")
MOD="$KIT_DIR/global/modules/team-seat"; TEAM="$HOME/.claude-team"; SJ="$DEST/settings.json"
if [ ! -d "$MOD" ]; then ok "모듈 패키지 없음 — 건너뜀"
else
  mhooks=""; for f in "$MOD"/hooks/*.sh; do [ -f "$f" ] && mhooks="$mhooks $(basename "$f")"; done
  # 등록 = command 마다 파일명 1개(split("/")|last — hook-obs 래퍼의 "… 경로 || exec 경로" 는 마지막 경로 1개로 센다.
  #   끝의 따옴표·공백은 [5b] 와 같이 뗀다).
  sj_ok=0; [ -f "$SJ" ] && command -v jq >/dev/null 2>&1 && jq -e 'type=="object"' "$SJ" >/dev/null 2>&1 && sj_ok=1
  reg_of() { [ "$sj_ok" = 1 ] && jq -r --arg e "$1" '[.hooks[$e][]?.hooks[]?.command // empty | split("/") | last | sub("[^A-Za-z0-9._-]+$";"")] | unique | .[]' "$SJ" 2>/dev/null; }
  nreg=0; for b in $mhooks; do for ev in PreToolUse SessionStart UserPromptSubmit StopFailure; do reg_of "$ev" | grep -qxF "$b" && nreg=$((nreg+1)); done; done
  if [ ! -d "$TEAM" ] && [ "$nreg" = 0 ]; then
    if [ -f "$SJ" ] && [ "$sj_ok" = 0 ]; then warn "settings.json 을 JSON 으로 못 읽음(jq 없음 또는 깨짐) — 모듈 훅 등록 여부를 몰라 [5d] 건너뜀"
    else ok "좌석 폴더(~/.claude-team) 없음·모듈 훅 미등록 — 건너뜀(메인 단독)"; fi
  else
    n5d=0; w5d() { warn "$*"; n5d=$((n5d+1)); }
    [ -f "$SJ" ] && [ "$sj_ok" = 0 ] && w5d "settings.json 을 JSON 으로 못 읽음(jq 없음 또는 깨짐) — 등록 점검 생략"
    [ -d "$TEAM" ] || w5d "모듈 훅이 등록돼 있는데 좌석 폴더(~/.claude-team)가 없음 — INSTALL.md 1단계 또는 등록 해제"
    # 훅 설치·실행권한·패키지와 동일성
    for b in $mhooks; do
      lf="$DEST/hooks/$b"
      if [ ! -f "$lf" ]; then w5d "모듈 훅 미설치: hooks/$b"; continue; fi
      [ -x "$lf" ] || w5d "모듈 훅 실행권한 없음: hooks/$b"
      cmp -s "$MOD/hooks/$b" "$lf" || w5d "모듈 훅 내용이 패키지와 다름: hooks/$b (어느 쪽이 신형인지 사람이 판정)"
    done
    # 등록 대조 = 패키지 조각(settings.hooks.json)의 (이벤트, 파일명) 쌍이 라이브에 있는가
    if [ "$sj_ok" = 1 ] && jq -e . "$MOD/settings.hooks.json" >/dev/null 2>&1; then
      while IFS=$'\t' read -r ev b; do
        [ -n "$b" ] || continue
        reg_of "$ev" | grep -qxF "$b" || w5d "모듈 훅 미등록: $ev → $b (INSTALL.md 7단계)"
      done < <(jq -r '.hooks | to_entries[] | .key as $e | .value[] | .hooks[] | "\($e)\t\(.command | split("/") | last | sub("[^A-Za-z0-9._-]+$";""))"' "$MOD/settings.hooks.json" 2>/dev/null)
      # 속성 대조 — 라이브에 그 (이벤트, 파일명) 등록이 있으면 그룹의 matcher 와 훅 객체의 onFailure 가 조각과 같은가(대조 속성 = 이 둘).
      #   같은 쌍이 라이브에 여러 번 있으면 두 속성이 함께 일치하는 등록이 하나도 없을 때 낸다. matcher 없음은 "", onFailure 없음은 null 로 본다.
      #   갱신 절차 = INSTALL.md 7단계(조각의 속성을 바꾼 뒤 라이브 등록과 어긋난 것을 여기서 잡는다).
      # ponytail: matcher "" 와 "*" 를 다른 값으로 본다 / 오탐이 나오면 두 값을 같은 값으로 정규화
      if pattr="$(jq -rs '
          def base: (.command // "") | tostring | split("/") | last | sub("[^A-Za-z0-9._-]+$";"");
          def mt: (.matcher // "") | tojson;
          def of: (.onFailure // null) | tojson;
          .[0] as $live
          | .[1].hooks | to_entries[] | .key as $e | .value[] | mt as $fm | .hooks[] | base as $b | of as $fo
          | [ ($live.hooks[$e] // [])[] | mt as $lm | (.hooks // [])[] | select(base == $b) | {m: $lm, o: of} ] as $l
          | select(($l | length) > 0 and ($l | any(.m == $fm and .o == $fo) | not))
          | ([ (if ($l | any(.m == $fm)) then empty else "matcher 라이브 \($l | map(.m) | unique | join("/")) · 패키지 \($fm)" end),
               (if ($l | any(.o == $fo)) then empty else "onFailure 라이브 \($l | map(.o) | unique | join("/")) · 패키지 \($fo)" end) ]
             | if length == 0 then ["matcher·onFailure 가 같은 등록에서 함께 일치하지 않음"] else . end) as $d
          | "\($e)\t\($b)\t\($d | join(" · "))"' "$SJ" "$MOD/settings.hooks.json" 2>/dev/null)"; then
        while IFS=$'\t' read -r ev b d; do
          [ -n "$b" ] || continue
          w5d "모듈 훅 등록 속성이 패키지와 다름: $ev → $b ($d) — INSTALL.md 7단계의 갱신 절차"
        done <<EOF_PATTR
$pattr
EOF_PATTR
      else w5d "모듈 훅 등록 속성을 대조하지 못함(라이브 hooks 가 이벤트별 배열·훅 객체 꼴이 아님) — 등록 속성 대조 생략"; fi
    elif [ "$sj_ok" = 1 ]; then w5d "패키지 settings.hooks.json 을 JSON 으로 못 읽음 — 등록 대조 생략"; fi
    if [ -d "$TEAM" ]; then
      # 필수 링크 — 좌석이 훅·스킬을 메인과 공유하는지(→ ~/.claude)
      for n in settings.json hooks skills rules-rationale; do
        if [ ! -e "$TEAM/$n" ]; then w5d "좌석 링크 없음: ~/.claude-team/$n"
        elif ! [ "$TEAM/$n" -ef "$DEST/$n" ]; then w5d "좌석 ~/.claude-team/$n 이 ~/.claude/$n 과 같은 대상이 아님(링크 확인)"; fi
      done
      # 좌석 규약 링크 — CLAUDE.md → rules-lite.md(Paseo 는 --append-system-prompt-file 이 무효라 이 링크가 규약을 싣는 유일한 경로)
      if [ ! -e "$TEAM/CLAUDE.md" ]; then w5d "좌석 링크 없음: ~/.claude-team/CLAUDE.md (→ rules-lite.md, INSTALL.md 2단계)"
      elif ! [ "$TEAM/CLAUDE.md" -ef "$TEAM/rules-lite.md" ]; then w5d "좌석 ~/.claude-team/CLAUDE.md 가 rules-lite.md 를 가리키지 않음 — 좌석에 좌석 규약이 안 실린다(INSTALL.md 2단계)"; fi
      # lite.json — 유효 JSON + 메인 전역 규약 제외(비우면 좌석이 위임 조항을 읽어 rules-lite 와 충돌) + 좌석 CLAUDE.md 는 제외하면 안 됨
      LJ="$TEAM/lite.json"
      if [ ! -f "$LJ" ]; then w5d "좌석 설정 없음: ~/.claude-team/lite.json (INSTALL.md 2단계)"
      elif ! command -v jq >/dev/null 2>&1 || ! jq -e 'type=="object"' "$LJ" >/dev/null 2>&1; then w5d "lite.json 을 JSON 으로 못 읽음 — 확인 필요"
      else
        jq -e --arg x "$HOME/.claude/CLAUDE.md" '(.claudeMdExcludes // []) | index($x)' "$LJ" >/dev/null 2>&1 \
          || w5d "lite.json claudeMdExcludes 에 필수 경로 없음: $HOME/.claude/CLAUDE.md"
        jq -e --arg x "$HOME/.claude-team/CLAUDE.md" '(.claudeMdExcludes // []) | index($x)' "$LJ" >/dev/null 2>&1 \
          && w5d "lite.json claudeMdExcludes 에 $HOME/.claude-team/CLAUDE.md 가 있음 — 좌석 규약(rules-lite)이 안 실린다(그 줄 삭제)"
      fi
      # 병합본 폴더 — claude-seat 래퍼가 만든다(있을 때만, 권한 700 이어야 한다)
      if [ -d "$TEAM/run" ]; then
        rp=$(stat -f %Lp "$TEAM/run" 2>/dev/null || stat -c %a "$TEAM/run" 2>/dev/null)
        [ "$rp" = 700 ] || w5d "~/.claude-team/run 권한이 700 아님(${rp:-?}) — chmod 700(래퍼가 exit 2 로 막는다)"
      fi
      [ -f "$TEAM/rules-lite.md" ] || w5d "좌석 규약 없음: ~/.claude-team/rules-lite.md (INSTALL.md 2단계)"
      # 옛 판 별칭 — append 가 남아 있으면 CLAUDE.md 링크와 겹쳐 rules-lite 가 두 번 실린다(셸 rc 를 읽기만 한다)
      for rc in "$HOME/.zshrc" "$HOME/.bashrc"; do
        [ -f "$rc" ] || continue
        grep -E '^[[:space:]]*alias claude-team=' "$rc" 2>/dev/null | grep -qF -- '--append-system-prompt-file' \
          && w5d "$rc 의 claude-team 별칭에 --append-system-prompt-file 이 남아 있음 — CLAUDE.md 링크와 겹쳐 rules-lite 가 두 번 실린다(INSTALL.md 4단계)"
      done
      # bin — 설치된 것만 패키지와 대조(래퍼를 설치하지 않은 머신은 bin 이 없어도 된다)
      for f in "$MOD"/claude-team/bin/*; do
        b="$(basename "$f")"; [ -e "$TEAM/bin/$b" ] || continue
        cmp -s "$f" "$TEAM/bin/$b" || w5d "좌석 bin 내용이 패키지와 다름: ~/.claude-team/bin/$b"
      done
      # agy 심 — 래퍼를 설치한 머신만. 심이 없거나 깨지면 셸이 다음 PATH 항목(실바이너리)을 조용히 실행한다(fail-open).
      #   ~/.zshrc 는 읽기만 하고 건수만 낸다(내용 미출력). 표지 줄 = 정확 일치 · 판정 = 마지막 표지 줄 뒤에 빈 줄·주석 밖의 줄이 없음(허용 목록).
      #   사람 셸의 command -v agy 는 보지 않는다(doctor 셸 ≠ Claude Bash 스냅샷 — 세션 PATH 는 래퍼가 실행마다 경고한다).
      # ponytail: ~/.zlogin 등 .zshrc 뒤에 읽히는 rc 의 PATH 변경은 보지 않는다 / 업그레이드 경로 = 같은 허용 목록 판정을 그 파일들에도
      if [ -f "$MOD/shims/agy" ] && [ -e "$TEAM/bin/agy-ro.sh" ]; then
        sh_l="$DEST/shims/agy"
        if [ ! -f "$sh_l" ]; then w5d "agy 심 미설치: ~/.claude/shims/agy (INSTALL.md 3b단계)"
        else
          [ -x "$sh_l" ] || w5d "agy 심 실행권한 없음: ~/.claude/shims/agy (chmod 755 — 없으면 셸이 실바이너리를 실행한다)"
          cmp -s "$MOD/shims/agy" "$sh_l" || w5d "agy 심 내용이 패키지와 다름: ~/.claude/shims/agy (어느 쪽이 신형인지 사람이 판정)"
        fi
        zl='export PATH="$HOME/.claude/shims:$PATH"  # claude-agy-shim'
        zn=0; [ -f "$HOME/.zshrc" ] && zn=$(awk -v L="$zl" '$0 == L { m = NR } END { print m + 0 }' "$HOME/.zshrc" 2>/dev/null)
        if [ "${zn:-0}" = 0 ]; then w5d "~/.zshrc 에 agy 심 PATH 표지 줄 없음 — 심이 PATH 에 안 들어간다(INSTALL.md 3b단계)"
        else
          za=$(awk -v n="$zn" 'NR > n && $0 !~ /^[[:space:]]*(#|$)/ { c++ } END { print c + 0 }' "$HOME/.zshrc" 2>/dev/null)
          [ "${za:-0}" = 0 ] || w5d "~/.zshrc 의 agy 심 PATH 줄 뒤에 유효 줄 ${za}개 — 심이 가려질 수 있다(표지 줄을 맨 끝으로, INSTALL.md 3b단계)"
        fi
      fi
      # 사후 감사 — 감사 스크립트와 로그 폴더가 있으면 최근 7일 래퍼 밖 print 실행을 본다(읽기 전용 · 경보 = 경고)
      if [ -f "$TEAM/bin/agy-audit.py" ] && [ -d "$HOME/.gemini/antigravity-cli/log" ]; then
        aout=$(python3 -I "$TEAM/bin/agy-audit.py" 2>&1); arc=$?
        case $arc in
          0) ;;
          1) w5d "래퍼 밖 실행 경보 — $(printf '%s\n' "$aout" | head -1) · 상세 = python3 -I ~/.claude-team/bin/agy-audit.py" ;;
          *) w5d "사후 감사 실행 실패(종료코드 $arc) — $(printf '%s\n' "$aout" | head -1)" ;;
        esac
      fi
    fi
    # 전역 조항 — 킷판에 없는 「추가」 조항 머리가 라이브 CLAUDE.md 에 있는가(bootstrap 재실행으로 지워졌는지)
    if [ -f "$MOD/claude-md-clauses.md" ] && [ -f "$DEST/CLAUDE.md" ]; then
      while IFS= read -r h; do
        [ -n "$h" ] || continue
        grep -qF -- "$h" "$DEST/CLAUDE.md" || w5d "전역 조항 없음: ${h} (claude-md-clauses.md 「추가」 — bootstrap 재실행 뒤면 INSTALL.md 8단계 재수행)"
      done < <(awk '/^## 추가/{f=1;next} /^## /{f=0} f' "$MOD/claude-md-clauses.md" | grep -oE '^- \*\*[^*]+\*\*')
    fi
    # Paseo provider — config.json 에서 claude-team provider 키만 jq 로 읽는다(같은 폴더의 자격 증명 파일은 열지 않는다)
    PC="$HOME/.paseo/config.json"
    if [ -f "$PC" ] && command -v jq >/dev/null 2>&1; then
      if ! jq -e 'type=="object"' "$PC" >/dev/null 2>&1; then w5d "Paseo 설정을 JSON 으로 못 읽음 — provider 점검 생략"
      elif ! jq -e '.agents.providers["claude-team"] | type=="object"' "$PC" >/dev/null 2>&1; then
        w5d "Paseo 설정에 claude-team provider 없음 — Paseo 에서 좌석을 못 연다(INSTALL.md 9단계, Paseo 미사용이면 무시)"
      else
        # command 원소를 한 줄에 하나씩(배열이 아니면 빈 출력)
        pcmd=$(jq -r '.agents.providers["claude-team"].command | if type=="array" then .[] | tostring else empty end' "$PC" 2>/dev/null)
        # 래퍼는 필수 — 없으면 Paseo 가 붙이는 --settings 가 lite.json 을 덮거나(--settings 있음) lite.json 이 아예 안 실린다(없음)
        swrap=$(printf '%s\n' "$pcmd" | grep -vE '^[A-Za-z_][A-Za-z0-9_]*=' | grep -E '(^|/)claude-seat\.sh$' | head -1)  # 대입 원소(CLAUDE_SEAT_BIN=… 등)는 래퍼 후보에서 뺀다
        if [ -z "$swrap" ]; then
          if printf '%s\n' "$pcmd" | grep -qE '^--settings(=|$)'; then
            w5d "Paseo claude-team provider 가 claude-seat.sh 없이 --settings 를 넘김 — Paseo 가 붙이는 --settings 가 lite.json 을 덮는다(INSTALL.md 9단계)"
          else
            w5d "Paseo claude-team provider 에 claude-seat.sh 가 없음 — Paseo 좌석에 lite.json(전역 제외·auto memory off)이 안 실린다(INSTALL.md 9단계)"
          fi
        else
          # 래퍼가 있으면 래퍼 파일·CLAUDE_SEAT_BIN·CLAUDE_SEAT_LITE 가 모두 있어야 한다(하나라도 없으면 래퍼가 매 기동 exit 2)
          [ -f "$swrap" ] && [ -x "$swrap" ] || w5d "Paseo claude-team provider 의 claude-seat.sh 가 실행 파일이 아님($swrap) — INSTALL.md 9단계 래퍼 설치"
          # 래퍼 계약 = 두 값 모두 절대경로(아니면 exit 2), BIN 이 래퍼 자신이면 exit 2
          sbin=$(printf '%s\n' "$pcmd" | sed -n 's/^CLAUDE_SEAT_BIN=//p' | head -1)
          case "$sbin" in /*) sbin_ok=1 ;; *) sbin_ok=0 ;; esac
          [ "$sbin_ok" = 1 ] && [ -x "$sbin" ] && [ -f "$sbin" ] || w5d "Paseo claude-team provider 의 CLAUDE_SEAT_BIN 이 없거나 절대경로 실행 파일이 아님(${sbin:-없음}) — command -v claude 절대경로로(INSTALL.md 9단계)"
          [ -n "$sbin" ] && [ -e "$swrap" ] && [ "$sbin" -ef "$swrap" ] && w5d "Paseo claude-team provider 의 CLAUDE_SEAT_BIN 이 claude-seat.sh 자신을 가리킴 — 실 claude 경로로(INSTALL.md 9단계)"
          slite=$(printf '%s\n' "$pcmd" | sed -n 's/^CLAUDE_SEAT_LITE=//p' | head -1)
          case "$slite" in /*) slite_ok=1 ;; *) slite_ok=0 ;; esac
          [ "$slite_ok" = 1 ] && [ -f "$slite" ] && [ -r "$slite" ] || w5d "Paseo claude-team provider 의 CLAUDE_SEAT_LITE 가 없거나 읽을 수 있는 절대경로 파일이 아님(${slite:-없음}) — ~/.claude-team/lite.json 절대경로로(INSTALL.md 9단계)"
          # 순서 — 첫 원소가 env 이고 모든 대입(CLAUDE_CONFIG_DIR=·CLAUDE_SEAT_*=)과 -u 가 래퍼 원소보다 앞이어야 env 가 처리한다(뒤면 래퍼 인자가 된다)
          # ponytail: 순서·첫 원소만 본다(env 옵션 문법 전체는 미검증) / 업그레이드 = INSTALL 9단계 7원소 모양과 자리표시 대조
          jq -e '.agents.providers["claude-team"].command as $c
            | ($c | to_entries | map(select((.value|tostring) as $s | ($s|test("(^|/)claude-seat\\.sh$")) and ($s|test("^[A-Za-z_][A-Za-z0-9_]*=")|not))) | .[0].key) as $w
            | ($c | to_entries | map(select((.value|tostring|test("^[A-Za-z_][A-Za-z0-9_]*=")) or .value == "-u")) | map(.key) | max // -1) as $v
            | ($c[0]|tostring|test("(^|/)env$")) and $v < $w' "$PC" >/dev/null 2>&1 \
            || w5d "Paseo claude-team provider 원소 순서가 어긋남 — 첫 원소 env, -u 와 모든 NAME=값 대입(CLAUDE_CONFIG_DIR=·CLAUDE_SEAT_* 등)은 claude-seat.sh 앞(INSTALL.md 9단계)"
        fi
        printf '%s\n' "$pcmd" | grep -qF -- '--append-system-prompt-file' \
          && w5d "Paseo claude-team provider 에 --append-system-prompt-file 이 있음 — Paseo(SDK 경로)에선 무효다, 빼고 CLAUDE.md 링크로 싣는다(INSTALL.md 9단계)"
      fi
    else ok "Paseo 설정 없음 — provider 점검 생략(Paseo 를 쓰지 않는 머신이면 정상)"; fi
    [ "$n5d" = 0 ] && ok "팀 좌석 모듈 정합(훅·등록·링크·lite.json·bin·조항)"
  fi
fi

_tl() {  # 표시용 — 홈 절대경로 앞부분을 ~ 로($HOME 과 그 물리 경로(pwd -P) 둘 다)
  local tl='~' v ph; ph=$(cd "$HOME" 2>/dev/null && pwd -P) || ph=$HOME
  v=${1/#"$HOME"/$tl}; printf '%s' "${v/#"$ph"/$tl}"
}
# 라이브 settings 의 hooks 꼴 = 이벤트별 배열 · 그룹 객체 · 그룹의 hooks 배열 · 훅 객체 — [5e]·[5h] 판정의 전제(아니면 판정 불가).
HSHAPE='(.hooks // {}) | type == "object" and all(.[]; type == "array" and all(.[]; type == "object" and ((.hooks // []) | type == "array") and all((.hooks // [])[]; type == "object")))'
# 훅 파일 판정([5e]·[5h] 공용) — 입력 = 따옴표를 걷은 등록 command 줄들(걷어서 "$X"/… 꼴도 한 낱말로 본다).
#   _htoks: stdin 의 command 줄들 → 경로 토큰 줄(.sh·.py·.js·.mjs 로 끝나는 낱말 · 앞의 NAME= 대입은 뗀다 · 정렬·중복 제거).
#   _hfile <토큰> <command 줄들>: ~/·$HOME/·${HOME}/ 를 풀어 HFP 에 두고 rc 로 알린다 — 0 정합 · 1 판정 안 함(그 밖의 변수가 남거나 상대경로)
#     · 2 파일 없음 · 3 실행권한 없음. 실행권한은 그 토큰이 인터프리터 뒤(`bash`·`sh`·`python`·`python3`·`node` `<토큰>`)나 `NAME=<토큰>` 이
#     아닌 자리에 한 줄에서라도 나올 때만 본다(직접 실행 — hook-obs 래퍼의 폴백 `exec <토큰>` 등).
# ponytail: 공백이 든 경로는 토큰 추출이 못 다룬다 · 인터프리터 예외는 인터프리터 바로 뒤에 토큰이 오는 꼴만 받는다(옵션이 끼거나
#   목록 밖 인터프리터면 실행권한 경고가 날 수 있다) / 업그레이드 = command 를 셸 단어로 쪼개 첫 실행 단어가 토큰 자신일 때만 실행권한을 본다
_htoks() { grep -oE '[^ ;|&()]+\.(sh|py|js|mjs)([ ;|&()]|$)' | sed -E -e 's/[ ;|&()]$//' -e 's/^[A-Za-z_][A-Za-z0-9_]*=//' | sort -u; }
_hfile() {
  local tok=$1 dc rest ip needx=0
  HFP=$tok
  case "$HFP" in "~/"*) HFP="$HOME/${HFP#\~/}" ;; '$HOME/'*) HFP="$HOME/${HFP#\$HOME/}" ;; '${HOME}/'*) HFP="$HOME/${HFP#\$\{HOME\}/}" ;; esac
  case "$HFP" in *'$'*|*'`'*) return 1 ;; /*) ;; *) return 1 ;; esac
  while IFS= read -r dc; do
    case "$dc" in *"$tok"*) ;; *) continue ;; esac
    rest=${dc//"=$tok"/}; for ip in bash sh python python3 node; do rest=${rest//"$ip $tok"/}; done
    case "$rest" in *"$tok"*) needx=1 ;; esac
  done <<EOF_HFC
$2
EOF_HFC
  [ -f "$HFP" ] || return 2
  if [ "$needx" = 1 ] && [ ! -x "$HFP" ]; then return 3; fi
  return 0
}

echo "=== [5e] 실패 시 차단 훅 등록(킷 템플릿 onFailure=block) · 운영 DB MCP 확인창(destructive-cmd-ask) matcher · 킷 실명 반출 ==="
# 실패 시 차단 등록 = 킷 템플릿 hooks 에서 onFailure 가 "block" 인 훅 객체
#   (모집단 = jq -r '.hooks|to_entries[]|.key as $e|.value[]|.hooks[]?|select(.onFailure=="block")|"\($e) \(.command)"' global/settings.json.template).
#   그 (이벤트, 훅 파일명)마다 ①라이브 같은 이벤트에 등록이 있는가 ②그 등록(훅 객체)마다 onFailure 가 "block" 인가 ③등록 command 가 가리키는
#   훅 파일의 실재·실행권한(판정 = 위 _hfile · 직접 실행 여부는 라이브 등록 command 전부에서 본다). onFailure 가 없으면 훅이 못 뜨거나 죽거나
#   시간 초과일 때 검사 없이 통과한다.
#   같은 훅 = command 안 '/hooks/<이름>.(sh|py|js|mjs)' 의 파일명(hook-obs.sh 제외 · 없으면 command 전체 — 아래 hnames = bootstrap-machine.sh
#   settings jq 의 hnames 와 같은 판정). 템플릿 쪽은 hn(command 전체로 물러나지 않음) — 이름을 못 뽑은 템플릿 등록은 판정 불가로 알린다.
#   모듈 조각(global/modules/team-seat/settings.hooks.json)의 등록 속성은 [5d] 가 본다. 여기서 판정한 경로 토큰(J5E)은 [5h] 가 다시 보지 않는다.
#   bootstrap 병합은 onFailure 가 없는 기존 등록에만 템플릿 값을 넣고 사용자가 정한 값은 둔다 — 그 밖(값이 다른 등록·bootstrap 을 다시 돌리지 않는
#   설치된 머신)은 손으로 넣는다(확인 = bootstrap-machine.sh 의 settings jq ⑤ · 라이브 편집 절차 = scripts/live-edit.sh 머리 주석).
# 운영 DB MCP 확인창 — 훅 판정 = 서버명 규칙(소문자화해 -db 로 끝나고 개발 DB 접미사가 아니면 ask). 개발 DB 접미사 = 명시 목록(-dev-db·-devserver-db) —
#   destructive-cmd-ask.sh 의 제거 목록과 아래 awk 를 함께 고친다. matcher 가 그 이름을 안 받으면 훅이 아예 안 돈다(무음 소실).
# 대조 표본 = example-*-db 이름(실명 아님) — Claude Code matcher 를 정규식 전체일치로 근사해 jq test 로 본다.
# ponytail: matcher 의 단순 문자열(정규식 아님) 판정 규칙은 근사 / 오판이 관측되면 Claude Code 의 matcher 판정 규칙으로 맞춘다.
J5E=''
HN_JQ='def hn: [(.command // "") | tostring | scan("/hooks/([A-Za-z0-9._-]+\\.(?:sh|py|js|mjs))") | .[0]] - ["hook-obs.sh"];
  def hnames: ((.command // "") | tostring) as $c | hn | if length > 0 then . else [$c] end;'
if ! command -v jq >/dev/null 2>&1; then warn "jq 없음 — 실패 시 차단 등록·destructive-cmd-ask matcher 판정 불가"
elif [ ! -f "$DEST/settings.json" ]; then warn "라이브 settings.json 없음 — 실패 시 차단 등록·destructive-cmd-ask matcher 판정 불가"
elif ! jq -e "$HSHAPE" "$DEST/settings.json" >/dev/null 2>&1; then
  warn "라이브 settings.json 의 hooks 를 이벤트별 배열·훅 객체 꼴로 못 읽음(JSON 깨짐·형식) — 실패 시 차단 등록·destructive-cmd-ask matcher 판정 불가"
else
  # matcher — destructive-cmd-ask 등록이 있을 때만(없으면 아래 실패 시 차단 대조가 미등록을 알린다)
  dm="$(jq -r "$HN_JQ"' [.hooks.PreToolUse[]? | select(any((.hooks // [])[]; any(hnames[]; . == "destructive-cmd-ask.sh"))) | (.matcher // "")] | .[]' "$DEST/settings.json" 2>/dev/null)"
  if [ -n "$dm" ]; then
    miss="$(printf '%s\n' "$dm" | jq -Rr 'select(length > 0) as $m | ["Bash","mcp__example-real-db__q","mcp__example-prod-db__q","mcp__example-prd-db__q"] | map(select(test("^(" + $m + ")$") | not)) | .[]' 2>/dev/null | sort -u | tr '\n' ' ')"
    [ -z "$miss" ] && ok "destructive-cmd-ask matcher 가 Bash·운영 DB MCP(-db 규칙) 를 받음" \
      || warn "destructive-cmd-ask matcher 가 받지 않는 호출: ${miss}— 킷 matcher(Bash|mcp__.*-[Dd][Bb]__.*) 로 교체(bootstrap 의 matcher 교체 조건은 bootstrap-machine.sh 의 settings jq)"
  fi
  if ! p5e="$(jq -r "$HN_JQ"' if ('"$HSHAPE"') then ((.hooks // {}) | to_entries[] | .key as $e | .value[] | (.hooks // [])[] | select(.onFailure == "block")
        | (hn | if length > 0 then .[] else "" end) as $b | "\($e)\t\($b)") else error("hooks") end' "$TMPL" 2>/dev/null)"; then
    warn "킷 템플릿(global/settings.json.template)을 못 읽음(없음·JSON 깨짐·hooks 가 이벤트별 배열·훅 객체 꼴이 아님) — 실패 시 차단 등록 판정 불가"
  elif [ -z "$p5e" ]; then ok "킷 템플릿에 실패 시 차단 등록(onFailure=block) 없음 — 대조 대상 없음"
  else
    acmd="$(jq -r '(.hooks // {})[][] | (.hooks // [])[] | .command | strings | gsub("[\n\t]"; " ")' "$DEST/settings.json" 2>/dev/null | tr -d "\"'")"
    while IFS=$'\t' read -r e b; do
      [ -n "$e" ] || continue
      if [ -z "$b" ]; then warn "킷 템플릿의 실패 시 차단 등록(hooks.$e)에서 훅 파일 이름(/hooks/<이름>.sh 등)을 못 뽑음 — 그 등록은 판정 불가"; continue; fi
      n=${b%.*}
      IFS=$'\t' read -r nreg nbad <<EOF_P5C
$(jq -r --arg e "$e" --arg b "$b" "$HN_JQ"' [(.hooks[$e] // [])[] | (.hooks // [])[] | select(any(hnames[]; . == $b))] | "\(length)\t\(map(select(.onFailure != "block")) | length)"' "$DEST/settings.json" 2>/dev/null)
EOF_P5C
      case "${nreg:-x}${nbad:-x}" in *[!0-9]*) warn "$n 등록을 라이브 settings.json 과 대조하지 못함 — 판정 불가"; continue ;; esac
      if [ "$nreg" = 0 ]; then
        warn "$n 가 $e 에 등록돼 있지 않음(킷 템플릿의 실패 시 차단 등록) — 킷 템플릿 global/settings.json.template 의 $n 등록 객체(matcher·onFailure 포함)를 머신 토큰(__HOME__ 등)을 치환한 뒤(bootstrap-machine.sh 의 subst 와 같은 치환) 라이브 settings.json 의 hooks.$e 에 넣는다(라이브 편집 = 킷 scripts/live-edit.sh)"
        continue
      fi
      [ "$nbad" = 0 ] && ok "$n 등록이 실패 시 차단(onFailure=block)" \
        || warn "$n 등록에 \"onFailure\": \"block\" 없음(${nbad}건) — 훅이 못 뜨거나 죽거나 시간 초과면 검사 없이 통과한다. 킷 템플릿 등록처럼 그 훅 객체에 추가(라이브 편집 = 킷 scripts/live-edit.sh)"
      pcmd="$(jq -r --arg e "$e" --arg b "$b" "$HN_JQ"' (.hooks[$e] // [])[] | (.hooks // [])[] | select(any(hnames[]; . == $b)) | .command | strings | gsub("[\n\t]"; " ")' "$DEST/settings.json" 2>/dev/null | tr -d "\"'")"
      ntok=0
      while IFS= read -r tok; do
        [ -n "$tok" ] && [ "${tok##*/}" = "$b" ] || continue
        ntok=$((ntok+1)); J5E="$J5E
$tok"
        _hfile "$tok" "$acmd"
        case $? in
          0) if [ -x "$HFP" ]; then ok "$n 훅 파일 실재·실행 가능($(_tl "$HFP"))"
             else ok "$n 훅 파일 실재($(_tl "$HFP") — 등록이 직접 실행하지 않아 실행 비트 불필요)"; fi ;;
          1) warn "$n 등록의 훅 파일 경로를 풀 수 없음($(_tl "$tok") — ~·\$HOME 밖의 변수나 상대경로) — 훅 파일 실재 판정 불가" ;;
          2) warn "$n 등록이 가리키는 훅 파일 없음: $(_tl "$HFP") — 등록의 경로가 맞으면 킷 global/hooks/$b 를 머신 토큰을 치환해(bootstrap-machine.sh 의 subst) 그 자리에 설치하고, 경로가 틀렸으면 등록의 command 를 고친다" ;;
          3) warn "$n 훅 파일 실행권한 없음(등록이 직접 실행한다): $(_tl "$HFP") — chmod +x $(_tl "$HFP")" ;;
        esac
      done <<EOF_P5T
$(printf '%s\n' "$pcmd" | _htoks)
EOF_P5T
      [ "$ntok" = 0 ] && warn "$n 등록 command 에서 훅 파일 경로(…/$b)를 못 뽑음 — 훅 파일 실재 판정 불가"
    done <<EOF_P5E
$(printf '%s\n' "$p5e" | sort -u)
EOF_P5E
  fi
fi
# 실명 반출 — 이 머신의 MCP 서버명 중 규칙상 운영 DB 인 이름이 킷(추적 + 미추적·무시 제외)에 있으면 경고. 이름만 다루고 접속정보는 읽지 않는다.
if command -v jq >/dev/null 2>&1; then
  pnames="$( { jq -r '.. | objects | .mcpServers? // empty | objects | keys[]' "$HOME/.claude.json" 2>/dev/null
               for f in "${PROJECTS_DIR:-$HOME/projects}"/*/.mcp.json; do [ -f "$f" ] && jq -r '.mcpServers // {} | keys[]' "$f" 2>/dev/null; done; } \
             | awk '{l=tolower($0); gsub(/-(dev|devserver)-db$/, "", l)} l ~ /-db$/' | sort -u)"
  if [ -z "$pnames" ]; then ok "운영 DB MCP 서버명 없음(~/.claude.json·PROJECTS_DIR/*/.mcp.json) — 반출 검사 대상 없음"
  else
    if git -C "$KIT_DIR" rev-parse --git-dir >/dev/null 2>&1; then kfiles="$(cd "$KIT_DIR" && git ls-files -co --exclude-standard)"
    else kfiles="$(cd "$KIT_DIR" && find . -type f ! -path './.git/*' ! -name machine.env)"; fi
    leak="$(cd "$KIT_DIR" && printf '%s\n' "$kfiles" | tr '\n' '\0' | xargs -0 grep -IlF -e "$(printf '%s\n' "$pnames")" 2>/dev/null | tr '\n' ' ')"
    [ -z "$leak" ] && ok "킷 실명 반출 0건(운영 DB 서버명 $(printf '%s\n' "$pnames" | grep -c .)개 대조)" \
      || warn "킷에 운영 DB MCP 실명 잔존: ${leak}— example-* 로 바꾸거나 플레이스홀더로(실명 비반출)"
  fi
fi

echo "=== [5f] 킷 push 검사 훅(githooks/pre-push) · 실명 목록 ==="
# 경고만(FAIL 불변). hooksPath 는 원본 체크아웃 githooks 의 절대경로여야 한다 — 상대경로면 githooks 가 없는 worktree 에서
#   훅을 못 찾아 무검사로 push 된다. 목록 파일 내용은 출력하지 않는다 — 판정 = 읽기(없음 / 있는데 못 읽음·유무 판정 불가)
#   뒤 권한·형식(BOM·CR·빈 줄). 읽기 판정 짝 = githooks/pre-push 의 실명 목록 정제부(dir_blocked 포함).
# hooksPath 점검 대상 = $KIT_DIR 클론 + machine.env 의 PUBLIC_SNAPSHOT_DIR(공개 스냅샷 클론 — 비우면 확인 안 함 정보 줄).
#   기준은 클론마다 그 클론 원본 체크아웃(git-common-dir 의 상위)의 githooks 절대경로다.
if git -C "$KIT_DIR" rev-parse --git-dir >/dev/null 2>&1; then
  kcommon="$(cd "$KIT_DIR" && cd "$(git rev-parse --git-common-dir)" 2>/dev/null && pwd -P)"
  want_hp="$(dirname "$kcommon")/githooks"
  hp="$(git -C "$KIT_DIR" config --get core.hooksPath 2>/dev/null || true)"
  case "$hp" in
    "") warn "킷 core.hooksPath 미설정 — push 검사 없음(실명 목록 먼저 → git -C <원본> config core.hooksPath $want_hp)" ;;
    /*) if [ "$(cd "$hp" 2>/dev/null && pwd -P)" = "$want_hp" ]; then ok "킷 core.hooksPath = 원본 체크아웃 githooks 절대경로"
        else warn "킷 core.hooksPath($hp)가 원본 체크아웃 githooks($want_hp)가 아님"; fi ;;
    *) warn "킷 core.hooksPath 가 상대경로($hp) — githooks 가 없는 worktree 에서 무검사 push(절대경로 $want_hp 로)" ;;
  esac
  if [ -f "$want_hp/pre-push" ]; then [ -x "$want_hp/pre-push" ] && ok "githooks/pre-push (+x)" || warn "githooks/pre-push 실행권한 없음(chmod +x)"
  else warn "원본 체크아웃에 githooks/pre-push 없음($want_hp)"; fi
else warn "킷이 git 체크아웃이 아님 — push 검사 훅 확인 생략"; fi
PSD="${PUBLIC_SNAPSHOT_DIR:-}"
if [ -z "$PSD" ]; then ok "공개 스냅샷 클론 hooksPath 확인 안 함(정보) — machine.env 의 PUBLIC_SNAPSHOT_DIR 미설정"
elif ! git -C "$PSD" rev-parse --git-dir >/dev/null 2>&1; then warn "PUBLIC_SNAPSHOT_DIR($(_tl "$PSD"))가 git 클론이 아님 — 경로를 확인"
else
  [ -e "$PSD/.public-snapshot" ] || warn "공개 스냅샷 클론($(_tl "$PSD")) 루트에 .public-snapshot 없음 — 공개 레포 경로가 맞는지 확인"
  pcommon="$(cd "$PSD" && cd "$(git rev-parse --git-common-dir)" 2>/dev/null && pwd -P)"
  pwant="$(dirname "$pcommon")/githooks"
  php="$(git -C "$PSD" config --get core.hooksPath 2>/dev/null || true)"
  case "$php" in
    "") warn "공개 스냅샷 클론($(_tl "$PSD")) core.hooksPath 미설정 — push 검사 없음(실명 목록 먼저 → git -C <클론> config core.hooksPath $(_tl "$pwant"))" ;;
    /*) if [ "$(cd "$php" 2>/dev/null && pwd -P)" = "$pwant" ]; then ok "공개 스냅샷 클론 core.hooksPath = 그 클론 원본 체크아웃 githooks 절대경로"
        else warn "공개 스냅샷 클론 core.hooksPath($(_tl "$php"))가 그 클론 원본 체크아웃 githooks($(_tl "$pwant"))가 아님"; fi ;;
    *) warn "공개 스냅샷 클론 core.hooksPath 가 상대경로($(_tl "$php")) — githooks 가 없는 worktree 에서 무검사 push(절대경로 $(_tl "$pwant") 로)" ;;
  esac
  if [ -f "$pwant/pre-push" ]; then [ -x "$pwant/pre-push" ] || warn "공개 스냅샷 클론 githooks/pre-push 실행권한 없음(chmod +x)"
  else warn "공개 스냅샷 클론 원본 체크아웃에 githooks/pre-push 없음($(_tl "$pwant"))"; fi
fi
SNF="${SCRUB_NAMES_FILE:-$DEST/scrub-names.txt}"
dir_blocked() {  # $1 = 경로 → 가장 가까운 존재 조상이 탐색(x) 불가 디렉터리면 rc 0. 짝 = githooks/pre-push 의 같은 이름 함수
  local d=$1 up
  while up=$(dirname -- "$d") && [ "$up" != "$d" ]; do
    d=$up
    if [ -e "$d" ] || [ -L "$d" ]; then [ -d "$d" ] && [ ! -x "$d" ]; return; fi
  done
  return 1
}
if [ ! -e "$SNF" ] && [ ! -L "$SNF" ] && ! dir_blocked "$SNF"; then
  warn "실명 목록 없음($SNF) — pre-push 실명 검사가 꺼진다(공개 레포는 push 차단)"
elif [ ! -f "$SNF" ] || [ ! -r "$SNF" ]; then
  warn "실명 목록을 읽을 수 없음($SNF) — pre-push 가 모든 push 를 차단(읽을 수 있는 일반 파일인지·상위 디렉터리 탐색 권한을 확인)"
else
  sp=$(stat -f %Lp "$SNF" 2>/dev/null || stat -c %a "$SNF" 2>/dev/null)
  [ "$sp" = 600 ] && ok "실명 목록 권한 600" || warn "실명 목록 권한이 600 아님(${sp:-?}) — chmod 600 $SNF"
  sfmt=""
  [ "$(head -c 3 "$SNF" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = efbbbf ] && sfmt="$sfmt BOM"
  LC_ALL=C grep -q "$(printf '\r')" "$SNF" 2>/dev/null && sfmt="$sfmt CR"
  LC_ALL=C grep -qE '^[[:space:]]*$' "$SNF" 2>/dev/null && sfmt="$sfmt 빈줄"
  [ -s "$SNF" ] || sfmt="$sfmt 빈파일"
  if ! sed -e "1s/^$(printf '\357\273\277')//" "$SNF" 2>/dev/null | tr -d '\r' | LC_ALL=C grep -q '[^[:space:]]'; then
    warn "실명 목록이 비어 있음($SNF) — pre-push 실명 검사가 꺼진다(공개 레포는 push 차단)"
  elif [ -z "$sfmt" ]; then ok "실명 목록 형식 정상(BOM·CR·빈 줄 없음)"
  else warn "실명 목록 형식:${sfmt} — 훅은 정제해 쓰지만 원본을 정리하세요(한 줄에 하나)"; fi
fi

echo "=== [5g] 전역 deny 대조(라이브 vs 킷 템플릿 · 의도 차이 등록 = settings-deny-kit-only.txt) ==="
# 경고만(FAIL 불변) · 읽기 전용. permissions.deny 가 문자열 배열이 아니면(키 없음·다른 형·JSON 깨짐) 판정 불가 경고.
# 판정: 라이브에만 = 템플릿 반영 후보 / 템플릿에만 있고 미등록 = 등록 또는 라이브 반영 / 등록돼 있는데 템플릿에 없음 = 등록이 낡음.
#   등록 = 이 사용자가 라이브에서 뺀 규칙 목록이다 — 등록 항목이 라이브·템플릿에 다 있으면(킷 기본값 그대로) 경고가 아니라 ✓ 정보 줄.
# ponytail: 규칙을 줄 단위로 대조한다(개행이 든 deny 문자열은 쪼개진다) / 업그레이드 = jq 안에서 집합 연산
DREG="$KIT_DIR/settings-deny-kit-only.txt"
_deny() { jq -r 'if (.permissions.deny | type) == "array" and all(.permissions.deny[]; type == "string") then .permissions.deny[] else error("deny") end' "$1" 2>/dev/null; }
_dl() { local l tl='~'; printf '%s\n' "$1" | while IFS= read -r l; do printf ' [%s]' "${l//"$HOME"/$tl}"; done; }   # 홈 절대경로는 ~ 로
if ! command -v jq >/dev/null 2>&1; then warn "jq 없음 — 전역 deny 대조 판정 불가"
elif [ ! -f "$DEST/settings.json" ]; then warn "라이브 settings.json 없음 — 전역 deny 대조 판정 불가"
elif ! dlv="$(_deny "$DEST/settings.json")"; then warn "라이브 settings.json 의 permissions.deny 를 문자열 배열로 못 읽음(키 없음·형식·JSON) — 전역 deny 대조 판정 불가"
elif ! dtv="$(_deny "$TMPL")"; then warn "킷 템플릿 permissions.deny 를 문자열 배열로 못 읽음 — 전역 deny 대조 판정 불가"
elif [ ! -f "$DREG" ] || [ ! -r "$DREG" ]; then warn "의도 차이 등록 파일 없음·못 읽음(settings-deny-kit-only.txt) — 전역 deny 대조 판정 불가"
else
  dlv="$(printf '%s\n' "$dlv" | LC_ALL=C sort -u | grep -v '^$')"; dtv="$(printf '%s\n' "$dtv" | LC_ALL=C sort -u | grep -v '^$')"
  drg="$(grep -v -e '^#' -e '^$' "$DREG" | LC_ALL=C sort -u)"
  d_a="$(LC_ALL=C comm -23 <(printf '%s\n' "$dlv") <(printf '%s\n' "$dtv") | grep -v '^$')"
  d_b="$(LC_ALL=C comm -13 <(printf '%s\n' "$dlv") <(printf '%s\n' "$dtv") | LC_ALL=C comm -23 - <(printf '%s\n' "$drg") | grep -v '^$')"
  d_c="$(LC_ALL=C comm -12 <(printf '%s\n' "$drg") <(printf '%s\n' "$dlv") | LC_ALL=C comm -12 - <(printf '%s\n' "$dtv") | grep -v '^$')"
  d_c2="$(LC_ALL=C comm -23 <(printf '%s\n' "$drg") <(printf '%s\n' "$dtv") | grep -v '^$')"
  [ -n "$d_a" ] && warn "deny 라이브에만:$(_dl "$d_a") — 킷 템플릿(global/settings.json.template) 반영 후보"
  [ -n "$d_b" ] && warn "deny 템플릿에만(의도 차이 미등록):$(_dl "$d_b") — 의도면 settings-deny-kit-only.txt 에 등록, 아니면 라이브에 반영"
  [ -n "$d_c" ] && ok "등록된 의도 차이 중 이 머신 라이브에 있는 것:$(_dl "$d_c") — 킷 기본값 그대로(새 머신이면 정상)"
  [ -n "$d_c2" ] && warn "deny 등록이 낡음(템플릿에 없음):$(_dl "$d_c2") — settings-deny-kit-only.txt 에서 삭제"
  [ -z "$d_a$d_b$d_c2" ] && ok "전역 deny 정합(라이브 $(printf '%s\n' "$dlv" | grep -c .) · 템플릿 $(printf '%s\n' "$dtv" | grep -c .) · 등록된 의도 차이 $(printf '%s\n' "$drg" | grep -c .))"
fi

echo "=== [5h] 정적 점검(훅 안의 위험 호출 · 등록 이벤트 이름·훅 파일 실재 · 허용 규칙에 박힌 비밀) ==="
# 경고만(FAIL 불변) · 읽기 전용. 입력(라이브 settings·훅 파일·프로젝트 settings)이 깨졌으면 조용히 넘기지 않고 판정 불가 경고를 낸다.
SJH="$DEST/settings.json"
sjh_ok=0
if ! command -v jq >/dev/null 2>&1; then warn "jq 없음 — 등록 command·이벤트 이름·허용 규칙 점검 판정 불가"
elif [ ! -f "$SJH" ]; then warn "라이브 settings.json 없음 — 등록 command·이벤트 이름 점검 판정 불가"
elif ! jq -e "$HSHAPE" "$SJH" >/dev/null 2>&1; then
  warn "라이브 settings.json 의 hooks 를 이벤트별 배열·훅 객체 꼴로 못 읽음(JSON 깨짐·형식) — 등록 command·이벤트 이름 점검 판정 불가"
else sjh_ok=1; fi
# 등록 command 를 한 줄에 하나씩 "이벤트<TAB>그룹 순번<TAB>훅 순번<TAB>command"(command 안의 줄바꿈·탭은 공백으로)
_hcmds() { [ "$sjh_ok" = 1 ] && jq -r '(.hooks // {}) | to_entries[] | .key as $e | .value | to_entries[] | .key as $g | (.value.hooks // []) | to_entries[] | select((.value.command | type) == "string") | "\($e)\t\($g)\t\(.key)\t\(.value.command | gsub("[\n\t]"; " "))"' "$SJH" 2>/dev/null; }
# ① 위험 호출 — 종료 훅이 비대화 claude 를 띄우면 그 세션의 종료가 다시 훅을 불러 재귀하고, 떼어 낸 프로세스(nohup·disown)는 훅 timeout 밖에서 계속 돈다.
#   판정 = 주석 줄(첫 비공백이 # 또는 //)을 뺀 줄에서 명령 자리의 낱말. 이름 목록 안의 낱말(뒤가 | ' " ) , 로 붙음)은 호출이 아니다.
#   claude: 앞이 줄 시작·공백·; & | ( ` { ! / 따옴표, 뒤에 같은 명령(; & | 전) 안에서 -p 또는 --print 낱말.
#   nohup: 앞이 줄 시작·공백·; & ( ` { ! /, 뒤에 공백과 인자. disown: 앞이 줄 시작·공백·; & ( ` { !, 뒤가 공백·; & 또는 줄 끝.
# ponytail: 셸 문법을 쪼개지 않는 줄 단위 정규식이다 — 문자열 안의 낱말을 호출로 잡을 수 있고, 인자 배열 꼴(['claude', '-p'])·한 줄에 이어 쓴 여러 줄 명령은 놓친다 / 업그레이드 = 언어별 파서(셸 단어 분해·python ast)로 호출 자리만 본다
RX_CL='(^|[[:space:];&|(`{!/"'"'"'])claude["'"'"']?([[:space:]]+[^[:space:];&|]+)*[[:space:]]+(-p|--print)([[:space:]=;&|)]|$)'
RX_NH='(^|[[:space:];&(`{!/])nohup[[:space:]]+[^[:space:]|&;)]'
RX_DO='(^|[[:space:];&(`{!])disown([[:space:];&]|$)'
_risky() {  # stdin 줄마다 → "줄번호<TAB>종류" (종류 = claude-p·nohup·disown 을 공백으로 이은 것)
  awk -v rc="$RX_CL" -v rn="$RX_NH" -v rd="$RX_DO" '
    /^[[:space:]]*(#|\/\/)/ { next }
    { k = ""; if ($0 ~ rc) k = k " claude-p"; if ($0 ~ rn) k = k " nohup"; if ($0 ~ rd) k = k " disown"
      if (k != "") printf "%d\t%s\n", NR, substr(k, 2) }'
}
n5h1=0; hscan=0
for hd in "$DEST/hooks" "$DEST/agent-scaffold/claude/hooks"; do
  [ -d "$hd" ] || continue
  while IFS= read -r hf; do
    [ -n "$hf" ] || continue
    if [ ! -r "$hf" ]; then warn "훅 파일을 읽을 수 없음: $(_tl "$hf") — 위험 호출 판정 불가(읽기 권한 확인)"; continue; fi
    hscan=$((hscan+1))
    while IFS=$'\t' read -r ln kd; do
      [ -n "$ln" ] || continue
      warn "훅 안의 위험 호출: $(_tl "$hf"):$ln ($kd) — 종료 훅의 비대화 claude 는 재귀하고 떼어 낸 프로세스는 훅 timeout 밖에서 돈다. 그 줄을 걷거나 동기 실행으로"
      n5h1=$((n5h1+1))
    done <<EOF_RISKY
$(_risky < "$hf")
EOF_RISKY
  done <<EOF_HF
$(find "$hd" -type f \( -name '*.sh' -o -name '*.py' -o -name '*.js' -o -name '*.mjs' \) ! -name '*.test.*' ! -name '*.bak*' ! -path '*/node_modules/*' 2>/dev/null)
EOF_HF
done
# ponytail: 파일 경로에 줄바꿈이 든 훅은 쪼개진다 / 업그레이드 = find -print0 와 read -d ''
if [ "$sjh_ok" = 1 ]; then
  while IFS=$'\t' read -r ev gi hi cmd; do
    [ -n "$ev" ] || continue
    while IFS=$'\t' read -r ln kd; do
      [ -n "$ln" ] || continue
      warn "등록 command 안의 위험 호출: ~/.claude/settings.json hooks.$ev[$gi].hooks[$hi] ($kd) — 그 등록의 command 에서 걷는다"
      n5h1=$((n5h1+1))
    done <<EOF_RISKC
$(printf '%s\n' "$cmd" | _risky)
EOF_RISKC
  done <<EOF_HC1
$(_hcmds)
EOF_HC1
fi
[ "$n5h1" = 0 ] && ok "훅 안의 위험 호출(claude -p·nohup·disown) 없음(훅 파일 ${hscan}개$([ "$sjh_ok" = 1 ] && printf ' · 등록 command'))"
# ② 등록 이벤트 이름 · 훅 파일 실재
# 이벤트 허용 목록 = Claude Code 공식 hooks 문서의 이벤트 표(기준일 2026-12-17 — 새 이벤트가 생기면 그 표를 보고 여기를 갱신한다).
HOOK_EVENTS=' SessionStart Setup UserPromptSubmit UserPromptExpansion PreSkillShellCommand PreToolUse PermissionRequest PermissionDenied PostToolUse PostToolUseFailure PostToolBatch Notification MessageDisplay SubagentStart SubagentStop TaskCreated TaskCompleted Stop StopFailure Interrupt TeammateIdle InstructionsLoaded ConfigChange CwdChanged DirectoryAdded FileChanged WorktreeCreate WorktreeRemove PreCompact PostCompact PreModelSwitch PostModelSwitch Elicitation ElicitationResult SessionEnd '
if [ "$sjh_ok" = 1 ]; then
  n5h2=0
  while IFS= read -r ev; do
    [ -n "$ev" ] || continue
    case "$HOOK_EVENTS" in *" $ev "*) ;; *) warn "settings.json hooks 의 이벤트 이름이 허용 목록 밖: $ev — 오타면 고치고, 새 이벤트면 doctor.sh [5h] 의 HOOK_EVENTS 를 공식 hooks 문서 표로 갱신"; n5h2=$((n5h2+1)) ;; esac
  done <<EOF_HEV
$(jq -r '(.hooks // {}) | keys[]' "$SJH" 2>/dev/null)
EOF_HEV
  # 훅 파일 실재·실행권한 — 등록 command 전부의 경로 토큰마다(판정 = [5e] 앞의 _htoks·_hfile · 그 밖의 변수가 남거나 상대경로면 판정하지 않는다).
  #   [5e] 가 판정한 토큰(J5E — 템플릿의 실패 시 차단 등록이 가리키는 훅 파일)은 다시 보지 않는다. 같은 command 의 다른 토큰(hook-obs.sh 등)은 여기서 본다.
  hcl="$(_hcmds | awk -F'\t' '{ print $4 }' | tr -d "\"'")"   # 따옴표를 걷어 "$X"/… 꼴도 한 낱말로 본다
  while IFS= read -r tok; do
    [ -n "$tok" ] || continue
    printf '%s\n' "$J5E" | grep -qxF -- "$tok" && continue
    _hfile "$tok" "$hcl"
    case $? in
      2) warn "등록이 가리키는 훅 파일 없음: $(_tl "$HFP") — 경로가 맞으면 킷 global/hooks(또는 모듈 hooks)의 같은 이름 훅을 머신 토큰을 치환해(bootstrap-machine.sh 의 subst) 그 자리에 설치하고, 틀렸으면 settings.json 의 그 등록 command 를 고친다"; n5h2=$((n5h2+1)) ;;
      3) warn "훅 파일 실행권한 없음(등록이 직접 실행한다): $(_tl "$HFP") — chmod +x $(_tl "$HFP")"; n5h2=$((n5h2+1)) ;;
    esac
  done <<EOF_HTOK
$(printf '%s\n' "$hcl" | _htoks)
EOF_HTOK
  [ "$n5h2" = 0 ] && ok "등록 이벤트 이름·훅 파일 실재·실행권한 정합(템플릿의 실패 시 차단 등록이 가리키는 훅 파일은 [5e])"
fi
# ③ 허용 규칙에 박힌 비밀 — permissions.allow 문자열을 jq 안에서 판정하고 위치(배열 순번)와 패턴 이름만 꺼낸다.
#   규칙 문자열·값은 셸 변수에 담지 않고 출력하지도 않는다. 값 자리가 와일드카드(* · 규칙 끝의 :*)·변수($X·${X})·명령 치환뿐이면 걸지 않는다.
#   대소문자 무시는 대입형에만. permissions·allow 키가 없으면(null 포함) 점검 대상 없음, 최상위·permissions 가 객체가 아니거나 allow 가 문자열 배열이 아니거나 JSON 이 깨졌으면 판정 불가 경고.
# ponytail: 정규식 꼴만 본다(인코딩·나눠 쓴 비밀은 못 잡는다) / 업그레이드 = 비밀 탐지 도구의 규칙 집합
SECRET_JQ='
  def val: gsub(":?\\*"; "") | gsub("\\$\\{[^}]*\\}|\\$\\([^)]*\\)?|\\$[A-Za-z_][A-Za-z0-9_]*|[*\"'"'"'`]"; "");
  def pats: [
    ["대입형", "(password|passwd|pwd|secret|token|api[_-]?key|access[_-]?key)[\"'"'"']?\\s*[=:]\\s*[\"'"'"']?(?<v>[^\\s\"'"'"'&;|)]{4,})", "gi"],
    ["환경변수형", "\\b(PGPASSWORD|MYSQL_PWD|[A-Z0-9_]*(TOKEN|SECRET|PASSWORD|API_KEY))=[\"'"'"']?(?<v>[^\\s\"'"'"'&;|)]+)", "g"],
    ["옵션형(--password)", "--password[=\\s]+[\"'"'"']?(?<v>[^\\s\"'"'"'&;|)]+)", "g"],
    ["옵션형(sshpass -p)", "\\bsshpass\\s+-p\\s*[\"'"'"']?(?<v>[^\\s\"'"'"'&;|)]+)", "g"],
    ["옵션형(mysql -p<값>)", "\\b(mysql|mysqldump|mysqladmin|mysqlimport|mysqlcheck|mysqlshow|mariadb|mariadb-dump)\\b[^|;&]*\\s-p(?<v>[^\\s\"'"'"'&;|)]+)", "g"],
    ["URL 자격", "://[^\\s/:@]+:(?<v>[^\\s/@]+)@", "g"],
    ["헤더(Authorization)", "Authorization:\\s*(Bearer|Basic)\\s+(?<v>[^\\s\"'"'"'&;|)]+)", "g"],
    ["키 접두", "(?<v>sk-ant-[A-Za-z0-9_-]{4,}|ghp_[A-Za-z0-9]{4,}|AKIA[0-9A-Z]{12,}|xox[a-z]-[A-Za-z0-9-]{4,})", "g"]
  ];
  if type != "object" then "판정불가"
  elif (.permissions | type) == "null" then empty
  elif (.permissions | type) != "object" then "판정불가"
  elif (.permissions.allow | type) == "null" then empty
  elif (.permissions.allow | type) != "array" or (all(.permissions.allow[]; type == "string") | not) then "판정불가"
  else .permissions.allow | to_entries[] | .key as $i | .value as $s
    | [ pats[] | .[0] as $n | .[1] as $re | .[2] as $fl | select([ $s | match($re; $fl) | .captures[] | select(.name == "v") | (.string // "") | val | select(length > 0) ] | length > 0) | $n ]
    | select(length > 0) | "\($i)\t\(join(","))"
  end'
n5h3=0; nsf=0
for sf in "$DEST/settings.json" "$DEST/settings.local.json" "${PROJECTS_DIR:-$HOME/projects}"/*/.claude/settings.json "${PROJECTS_DIR:-$HOME/projects}"/*/.claude/settings.local.json; do
  [ -f "$sf" ] || continue
  command -v jq >/dev/null 2>&1 || break
  nsf=$((nsf+1))
  if ! sres="$(jq -r "$SECRET_JQ" "$sf" 2>/dev/null)"; then warn "허용 규칙 비밀 점검 판정 불가(JSON 을 못 읽음): $(_tl "$sf")"; n5h3=$((n5h3+1)); continue; fi
  while IFS=$'\t' read -r si sn; do
    [ -n "$si" ] || continue
    if [ "$si" = 판정불가 ]; then warn "허용 규칙 비밀 점검 판정 불가(최상위·permissions 가 객체가 아니거나 allow 가 문자열 배열이 아님): $(_tl "$sf")"
    else warn "허용 규칙에 비밀 꼴: $(_tl "$sf") permissions.allow[$si] ($sn) — 그 규칙을 지우고 값은 비밀 저장소·환경변수로 옮긴다(규칙 문자열은 이 출력에 싣지 않는다)"; fi
    n5h3=$((n5h3+1))
  done <<EOF_SEC
$sres
EOF_SEC
done
[ "$n5h3" = 0 ] && command -v jq >/dev/null 2>&1 && ok "허용 규칙에 비밀 꼴 없음(settings 파일 ${nsf}개)"

echo "=== [5i] 확인(ask) 규칙 대조(킷 템플릿에만 있는 규칙 = 이 머신에 빠진 것) ==="
# 경고만(FAIL 불변) · 읽기 전용. 판정 = 템플릿 permissions.ask 규칙 중 라이브 permissions 의 allow·ask·deny 어디에도 없는 것이 경고
#   (allow·deny 에 같은 규칙이 있으면 사용자 결정 — bootstrap-machine.sh settings jq ⑥ 과 같은 판정, 그 규칙은 ✓ 정보 줄에 싣는다).
#   라이브에만 있는 ask 규칙은 대조 대상 밖 — 건수만 싣고 규칙 문자열은 출력하지 않는다(머신 고유 서버명이 들 수 있다).
#   출력하는 규칙 문자열 = 템플릿 쪽 값뿐. 최상위·permissions 가 객체가 아니거나 allow·ask·deny 가 문자열 배열(또는 없음)이 아니거나
#   JSON 값이 정확히 1개가 아니면 판정 불가 경고.
# ponytail: 규칙을 문자열 완전일치로 대조하고 템플릿 규칙의 머신 토큰(__HOME__ 등)은 치환하지 않는다 — 같은 뜻의 다른 표기·토큰이 든 규칙은
#   빠진 것으로 보인다 / 업그레이드 = bootstrap-machine.sh 의 subst 와 같은 치환 뒤 권한 규칙 표기를 정규화해 대조
ASK_JQ='def rules: if type != "object" then null
    elif (.permissions | type) == "null" then {allow: [], ask: [], deny: []}
    elif (.permissions | type) != "object" then null
    else .permissions | {allow: (.allow // []), ask: (.ask // []), deny: (.deny // [])}
      | if all(.[]; type == "array" and all(.[]; type == "string")) then . else null end
    end;
  def show: map(gsub("[\n\t]"; " ") | " [\(.)]") | join("");'
_askok() { jq -es "$ASK_JQ"' length == 1 and (.[0] | rules) != null' "$1" >/dev/null 2>&1; }
if ! command -v jq >/dev/null 2>&1; then warn "jq 없음 — 확인(ask) 규칙 대조 판정 불가"
elif [ ! -f "$DEST/settings.json" ]; then warn "라이브 settings.json 없음 — 확인(ask) 규칙 대조 판정 불가"
elif ! _askok "$DEST/settings.json"; then warn "라이브 settings.json 의 permissions 를 못 읽음(JSON 깨짐·최상위나 permissions 가 객체가 아님·allow·ask·deny 가 문자열 배열이 아님) — 확인(ask) 규칙 대조 판정 불가"
elif ! _askok "$TMPL"; then warn "킷 템플릿(global/settings.json.template)의 permissions 를 못 읽음(없음·JSON 깨짐·형식) — 확인(ask) 규칙 대조 판정 불가"
else
  a_m=''; a_i=''; a_t=''; a_l=''; a_o=''
  while IFS=$'\t' read -r k v w x; do
    case "$k" in M) a_m=$v ;; I) a_i=$v ;; N) a_t=$v; a_l=$w; a_o=$x ;; esac
  done <<EOF_ASK
$(jq -rn --slurpfile l "$DEST/settings.json" --slurpfile t "$TMPL" "$ASK_JQ"'
    ($l[0] | rules) as $L | ($t[0] | rules) as $T | ($T.ask | unique) as $ta
    | ($ta - ($L.allow + $L.ask + $L.deny)) as $miss
    | "M\t\($miss | show)", "I\t\($ta - $L.ask - $miss | show)",
      "N\t\($ta | length)\t\($L.ask | unique | length)\t\($L.ask - $T.ask | unique | length)"' 2>/dev/null)
EOF_ASK
  case "${a_t:-x}${a_l:-x}${a_o:-x}" in
    *[!0-9]*) warn "확인(ask) 규칙을 대조하지 못함 — 판정 불가" ;;
    *) if [ "$a_t" = 0 ]; then ok "킷 템플릿에 확인(ask) 규칙 없음 — 대조 대상 없음"
       else
         [ -n "$a_m" ] && warn "확인(ask) 규칙이 이 머신에 없음(템플릿에만):$a_m — 라이브 settings.json 의 permissions.ask 에 넣는다(라이브 편집 = 킷 scripts/live-edit.sh begin → 사본 편집 → commit). 일부러 뺀 규칙이면 같은 규칙을 allow 나 deny 에 둔다(그러면 사용자 결정으로 보고 경고하지 않는다)"
         [ -n "$a_i" ] && ok "템플릿 확인(ask) 규칙 중 라이브 allow·deny 에 둔 것(사용자 결정 — 경고 안 함):$a_i"
         [ -z "$a_m" ] && ok "확인(ask) 규칙 정합(템플릿 ${a_t}건 모두 라이브 allow·ask·deny 에 있음 · 라이브 ask ${a_l}건 중 템플릿 밖 ${a_o}건 — 대조 대상 밖, 값 미출력)"
       fi ;;
  esac
fi

echo "=== [6] JVM 빌드 관문(선택) ==="
if [ -n "${MAVEN_REPO:-}" ]; then :; else MAVEN_REPO="$HOME/maven_repo/maven/repository"; fi
[ -d "$MAVEN_REPO" ] && ok "maven 로컬레포 존재($MAVEN_REPO)" || warn "maven 오프라인 레포 없음($MAVEN_REPO) — eGov 오프라인 빌드 시 필요(SETUP.md 참조)"

echo "=== [7] Playwright 시각검증 의존(선택) ==="
PV="$DEST/skills/playwright-verify"
if [ -d "$PV" ]; then
  [ -d "$PV/node_modules" ] && ok "playwright node_modules 설치됨" || warn "playwright 의존 미설치 — 시각검증 쓰려면: (cd $PV && npm ci && npx playwright install chromium)"
else warn "playwright-verify 스킬 없음"; fi

echo "=== [9] 상시 로드 규약 크기 · 백업(.bak) 잔존 (비차단 경고) ==="
# 전역 CLAUDE.md 는 매 세션 무조건 로드되는 고정비 — 상한(기본 20KB)을 넘으면 경고만 한다(축소는 사용자 승인 후·유실 대조표 필수).
RULES_MAX_KB="${RULES_MAX_KB:-20}"
if [ -f "$DEST/CLAUDE.md" ]; then
  rsz=$(wc -c < "$DEST/CLAUDE.md" | tr -d ' ')
  if [ "$rsz" -gt $((RULES_MAX_KB * 1024)) ]; then warn "전역 CLAUDE.md ${rsz}B > ${RULES_MAX_KB}KB — 규칙 문장+포인터 3줄로 줄이고 서사는 rules-rationale/ 로(승인 후)"
  else ok "전역 CLAUDE.md ${rsz}B (≤ ${RULES_MAX_KB}KB)"; fi
fi
# .bak 은 편집 직후의 안전망일 뿐 — 원본은 킷 git 이 보존한다. 오래 남으면 드리프트 대조(위 [5])의 잡음이 된다.
bak_n=$(find "$DEST/hooks" "$DEST/agents" "$DEST/rules-rationale" "$DEST/skills" -maxdepth 2 -name '*.bak*' 2>/dev/null | wc -l | tr -d ' ')
if [ "$bak_n" -gt 0 ]; then warn "라이브 .bak 잔존 ${bak_n}개 — 원본이 킷 git 에 있으면 보관 폴더로 옮겨 정리(영구 삭제는 사용자가 정한 보존 기간 뒤 — 전역 규약 「편집 안전」): find ~/.claude/{hooks,agents,rules-rationale,skills} -maxdepth 2 -name '*.bak*'"
else ok ".bak 잔존 없음"; fi

echo
echo "(설치·등록 검진만 수행 — 훅 판정 로직의 동작 검증은: ./test-hooks.sh)"
[ "$FAIL" = 0 ] && echo "== 결과: 정상(경고는 스택/선택 항목) ==" || echo "== 결과: 문제 있음(위 ✗ 조치) =="
exit $FAIL