#!/usr/bin/env bash
# hook-policy: 강제=안내 · 도구부재=통과
# SessionStart 전역 훅 — 현재 레포의 .claude/hooks·.claude/workflows 를 킷(~/.claude/agent-scaffold/claude/…)과 대조해
# 드리프트를 보고하고 "지연 전파" 판정을 제안한다(경고형). 층 B(hooks 최상위·lib/)·워크플로는 설정값 줄(VAR=)·# 주석을
# 비교에서 제외해 레포별 값 차이는 드리프트로 세지 않는다.
# 층 A(커밋 게이트 디스패처 .claude/hooks/git/ + .claude/scripts/install-git-hooks.sh)는 레포에 hooks/git 폴더가 있을 때만
# 대조하고, # 주석 줄만 뺀다(VAR= 줄과 `# claude-layer-a-` 표지 줄은 비교에 남긴다) — GATES=·HOOKS= 를 고친 디스패처가 보이게.
# workflows 를 모집단에 넣은 이유(2026-09-23): 리뷰 엔진(commit-review.js)이 형제 레포에서 구판으로 남아도
# hooks 만 대조하던 이 훅은 알리지 못했다 — 지연 전파 모델이 워크플로 드리프트를 구조적으로 못 봤다.
# 전역 층(라이브 ~/.claude ↔ 버전관리 킷 global/)도 대조한다(2026-10-02): 킷 doctor [5c] 는 CLAUDE.md·rules-rationale 을
# 스크럽 변종이라 빼고, doctor 는 감사 때만 돈다 — 라이브에 더한 조항이 킷에 안 가도 아무도 알리지 않았다.
# 내용은 스크럽으로 달라지므로 조항 머리(`- **…**`) 집합과 근거 문서의 파일 집합·`## ` 절 수를 본다.
# 층별 발화 빈도(일자 마커 = $HOME/.claude 아래 파일, 값 = 발화한 날짜):
#  레포 층 = 프로젝트 경로·일자당 1회(.kit-drift-check<경로 slug>) — 킷 세션 여부와 무관.
#   레포에 .claude/hooks 가 있으면 같은 빈도로 레포 CLAUDE.md 의 폐기된 리뷰 엔진 문구(OBS_RE)도 줄 번호로 보고한다 — 훅 차이가 0 이어도 낸다.
#  전역 층 = 킷 세션(원본 체크아웃·그 worktree)에서 머신·일자당 1회(.kit-drift-check-global).
#  킷 후보 큐 = 킷 세션은 큐에 줄이 있으면 매번 건수 줄(마커 없음) / 그 밖 세션은 적체 조건이 맞을 때 일자당 1회 알림(.kit-candidates-alert).
#  좌석(CLAUDE_CONFIG_DIR 의 마지막 경로 성분 = .claude-team·.claude-api)은 모든 층을 끄고 마커도 건드리지 않는다 — 좌석은 드리프트를 고치지 않는다.
command -v jq >/dev/null 2>&1 || exit 0
proj="${CLAUDE_PROJECT_DIR:-$PWD}"
K="$HOME/.claude/agent-scaffold/claude/hooks"
R="$proj/.claude/hooks"
KW="$HOME/.claude/agent-scaffold/claude/workflows"
RW="$proj/.claude/workflows"
today=$(date +%F)

# 보고할 것이 있으면 JSON 1개로 내보내고 끝낸다(SessionStart 출력은 한 번뿐이라 두 절을 합친다).
# $1 = additionalContext(모델용 본문) / $2 = systemMessage(사용자 화면 요약 — 수치와 다음 행동만, 경로·파일명·해시 없음).
# 둘 중 하나만 있어도 내보내고, 빈 쪽 키는 넣지 않는다(비킷 세션의 큐 적체 알림 = systemMessage 단독).
# 마커는 출력 전에 찍히므로 모델이 경고를 사용자에게 전하지 않으면 그날 다시 뜨지 않는다 — 그래서 요약은 화면에 직접 낸다.
finish() {
  [ -n "$1$2" ] || exit 0
  jq -n --arg c "$1" --arg s "${2:-}" \
    '(if $c != "" then {hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$c}} else {} end) + (if $s != "" then {systemMessage:$s} else {} end)'
  exit 0
}
NEXT='처리하려면 "킷 드리프트 방향 제안해"'
cnt() { printf '%s\n' "$1" | grep -c .; }   # 비어 있으면 0

# ── 세션 판정 ── 좌석이면 여기서 끝낸다(무출력·마커 미소비). 판정은 경로 마지막 성분으로 — 부분 문자열이면 HOME 경로에
# 같은 글자가 든 메인 세션도 좌석으로 잡힌다.
cfg="${CLAUDE_CONFIG_DIR:-}"; cfg="${cfg%/}"
case "${cfg##*/}" in .claude-team|.claude-api) exit 0 ;; esac
# mode = kit(이 프로젝트와 킷의 git 공통 디렉터리가 같음) | other. 공통 디렉터리는 원본 체크아웃과 그 worktree 가 같은 값이라
# 둘 다 킷이다. 어느 한쪽이라도 git 판정이 비면 other. 킷 쪽은 KITROOT 에 .git(원본 = 디렉터리, worktree = 파일)이 있어야 한다 —
# git 아닌 사본이 상위 git 레포(예: HOME dotfiles) 안에 있으면 git -C 가 상위로 올라가 그 아래 git 아닌 세션이 모두 킷이 된다.
# korig = 킷 세션 중 원본 체크아웃(프로젝트의 git 디렉터리 = 공통 디렉터리)이면 1.
KITROOT="${KIT_DIR:-$HOME/claude-agent-kit}"
# gcommon <디렉터리> [rev-parse 경로 옵션, 기본 --git-common-dir] → pwd -P 로 정규화한 절대경로(실패면 빈 값)
gcommon() { (unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR; g=$(git -C "$1" rev-parse --path-format=absolute "${2:---git-common-dir}" 2>/dev/null) && [ -n "$g" ] && cd "$g" 2>/dev/null && pwd -P); }
mode=other; korig=0; gb=''
ga=$(gcommon "$proj"); [ -e "$KITROOT/.git" ] && gb=$(gcommon "$KITROOT")
if [ -n "$ga" ] && [ -n "$gb" ] && [ "$ga" = "$gb" ]; then
  mode=kit
  [ "$(gcommon "$proj" --git-dir)" = "$ga" ] && korig=1
fi

# ── 전역 층 ── 킷 세션일 때 돈다(그 밖 세션은 건너뛰고 마커도 건드리지 않는다). 킷이 없는 머신이면 조용히 건너뛴다.
# 대조 기준 KG = KIT_DIR(기본 ~/claude-agent-kit)의 작업 트리 — worktree 세션도 자기 트리가 아니라 이 트리와 비교한다.
# gsec·gsum = 레포 절 뒤에 붙는 꼬리 절(전역 층 + 아래 큐 절).
gsec=''; gsum=''
KG="$KITROOT/global"
gmarker="$HOME/.claude/.kit-drift-check-global"
if [ "$mode" = kit ] && [ -f "$KG/CLAUDE.md" ] && [ -f "$HOME/.claude/CLAUDE.md" ] && [ "$(cat "$gmarker" 2>/dev/null)" != "$today" ]; then
  printf '%s' "$today" > "$gmarker" 2>/dev/null || true
  # 의도적으로 킷에 넣지 않는 항목(조항 머리 원문 또는 rules-rationale/<파일>) — 한 줄 하나, # 주석 허용.
  gexcl="${KG%/global}/kit-drift-exclude.txt"
  heads() { grep -oE '^- \*\*[^*]+\*\*' "$1" 2>/dev/null | sort -u; }
  excl() { if [ -f "$gexcl" ]; then grep -vxF -f <(grep -vE '^[[:space:]]*(#|$)' "$gexcl"); else cat; fi; }
  glive=$(comm -23 <(heads "$HOME/.claude/CLAUDE.md") <(heads "$KG/CLAUDE.md") | excl)
  gkit=$(comm -13 <(heads "$HOME/.claude/CLAUDE.md") <(heads "$KG/CLAUDE.md") | excl)
  rdiff=()
  for lf in "$HOME/.claude/rules-rationale"/*.md; do
    [ -f "$lf" ] || continue
    key="rules-rationale/$(basename "$lf")"
    [ -n "$(printf '%s\n' "$key" | excl)" ] || continue
    if [ ! -f "$KG/$key" ]; then rdiff+=("$key(킷없음)"); continue; fi
    [ "$(grep -c '^## ' "$lf")" = "$(grep -c '^## ' "$KG/$key")" ] || rdiff+=("$key(절 수)")
  done
  for kf in "$KG/rules-rationale"/*.md; do
    [ -f "$kf" ] || continue
    key="rules-rationale/$(basename "$kf")"
    [ -f "$HOME/.claude/$key" ] || rdiff+=("$key(라이브없음)")
  done
  if [ -n "$glive$gkit" ] || [ ${#rdiff[@]} -gt 0 ]; then
    gsec="[킷 드리프트·전역 층 — 원본 작업 트리 기준] 라이브 ~/.claude ↔ ${KG} 대조(조항 머리 집합·근거 문서 절 수 — 내용은 스크럽 변종이라 보지 않는다):
 라이브에만 있는 조항:
$(printf '%s\n' "${glive:-  없음}" | sed 's/^/  /')
 킷에만 있는 조항:
$(printf '%s\n' "${gkit:-  없음}" | sed 's/^/  /')
 근거 문서: ${rdiff[*]:-없음}
작업 시작 전에 사용자에게 제안하라: 라이브가 보통 정본이다 → 킷에 스크럽본(회사·프로젝트명 제거)을 반영한다. 킷에 넣지 않기로 한 항목은 킷 루트의 $(basename "$gexcl") 에 한 줄씩 등록한다(사용자 승인 후). 반영·등록은 이 세션 작업 트리에서 고쳐 커밋 → main 반영(대조 기준은 원본 작업 트리 ${KG%/global})."
    gsum="[킷 드리프트·전역] 라이브에만 조항 $(cnt "$glive") · 킷에만 조항 $(cnt "$gkit") · 근거 문서 차이 ${#rdiff[@]} — $NEXT"
  fi
fi

# ── 킷 후보 큐 ── ~/.claude/kit-candidates.md + 꺼내다 남은 kit-candidates.processing-*.md(같은 디렉터리). 이 훅은 읽기만 하고
# 건수·날짜만 낸다(줄 내용은 출력하지 않는다). 한 줄 형식 = `YYYY-MM-DD | <레포> | <층·경로> | <내용>` — 빈 줄은 세지 않고,
# 형식(날짜 월·일 범위 포함)에 안 맞는 줄은 "형식 밖"으로 따로 세며 날짜 판정에서 뺀다. 파일이 없으면 0건.
# 킷 세션 = 큐에 줄이 있으면 매번(마커 무관) 건수 줄 / 그 밖 세션 = 가장 오래된 날짜가 7일 초과이거나 20줄 이상이면 화면 한 줄,
# 일자 마커 qmarker 로 하루 1회(전역 마커와 별개 파일 — 비킷 알림이 킷 세션의 전역 보고를 먹지 않게).
# grep -a = NUL 이 섞인 파일도 텍스트로 읽는다(이진 취급이면 -h 는 "Binary file … matches" 를, 구현에 따라 -c 는 빈 값을 내
# 날짜·건수 판정이 조용히 꺼진다).
QRE='^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01]) [|] [^|]*[^|[:space:]][^|]* [|] [^|]*[^|[:space:]][^|]* [|] .*[^[:space:]]'
qfiles=(); qn=0; qp=0; qall=0; qold=''
for f in "$HOME/.claude/kit-candidates.md" "$HOME/.claude"/kit-candidates.processing-*.md; do [ -f "$f" ] && qfiles+=("$f"); done
for f in "${qfiles[@]}"; do
  ok=$(LC_ALL=C grep -acE "$QRE" "$f" 2>/dev/null); all=$(LC_ALL=C grep -acv '^[[:space:]]*$' "$f" 2>/dev/null)
  case "$ok" in ''|*[!0-9]*) ok=0 ;; esac
  case "$all" in ''|*[!0-9]*) all=0 ;; esac
  qn=$((qn + ok)); qall=$((qall + all))
  case "$f" in */kit-candidates.processing-*) qp=$((qp + ok)) ;; esac
done
qbad=$((qall - qn))
[ ${#qfiles[@]} -gt 0 ] && qold=$(LC_ALL=C grep -ahE "$QRE" "${qfiles[@]}" 2>/dev/null | cut -c1-10 | LC_ALL=C sort | head -n 1)
ymd='[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'
case "$qold" in $ymd) ;; *) qold='' ;; esac
if [ "$mode" = kit ] && [ "$qall" -gt 0 ]; then
  # 꺼내기 주체 = 원본 체크아웃 킷 세션(정본 = 킷 memory kit-operating-rulings 의 큐 절) — worktree 세션엔 그 사실을 붙인다.
  if [ "$korig" = 1 ]; then qwho='이 세션(원본 체크아웃)이 그 주체다'; else qwho='이 worktree 세션 몫이 아니다(원본 체크아웃 세션 몫)'; fi
  qsec="[킷 후보 큐] 대기 ${qn}건(꺼내다 남은 processing 파일 ${qp}건 포함) · 형식 밖 ${qbad}줄 · 가장 오래된 날짜 ${qold:-없음} — 꺼내기 = 원본 체크아웃 킷 세션이 사용자에게 제안한 뒤(절차 = 킷 memory kit-operating-rulings 의 큐 절, processing 잔존부터) — ${qwho}."
  gsec="${gsec:+$gsec

}$qsec"
  qsum="[킷 후보 큐] 대기 ${qn}건(처리 중 ${qp}) · 형식 밖 ${qbad}줄"
  gsum="${gsum:+$gsum
}$qsum"
elif [ "$mode" = other ]; then
  qmarker="$HOME/.claude/.kit-candidates-alert"
  qcut=$(date -v-7d +%F 2>/dev/null || date -d '7 days ago' +%F 2>/dev/null)
  case "$qcut" in $ymd) ;; *) qcut='' ;; esac   # 날짜 계산 실패 → 날짜 조건만 끄고 줄 수 조건은 남긴다
  if [ "$(cat "$qmarker" 2>/dev/null)" != "$today" ] && { [ "$qall" -ge 20 ] || { [ -n "$qold" ] && [ -n "$qcut" ] && [[ "$qold" < "$qcut" ]]; }; }; then
    printf '%s' "$today" > "$qmarker" 2>/dev/null || true
    gsum="[킷 후보 큐] 적체 ${qn}건(가장 오래된 날짜 ${qold:-없음} · 형식 밖 ${qbad}줄) — 원본 체크아웃 킷 세션에서 꺼내 처리하세요"
  fi
fi

[ -d "$R" ] && [ -d "$K" ] || finish "$gsec" "$gsum"
ACC="$proj/.claude/kit-drift-accepted.txt"
# 층 A 지문 등록 건수 = 레포 hooks/git 이 있으면 세션마다(일자 마커 앞) 화면 요약에 붙인다 — 커밋 게이트 디스패처의 지문 등록이
# 등록 뒤에도 보이게 한다. 형식이 맞는 줄(키 = git/<이름>·scripts/install-git-hooks.sh, 둘째 칸 = hex32 또는 MISSING)을 세며,
# 해시가 지금 파일과 맞는지(유효 여부)는 보지 않는다 — 그 판정은 아래 대조가 한다.
if [ -d "$R/git" ] && [ -f "$ACC" ]; then
  acnt=$(awk '($1 ~ /^git\/[A-Za-z0-9._-]+$/ || $1 == "scripts/install-git-hooks.sh") && ($2 == "MISSING" || (length($2) == 32 && $2 !~ /[^0-9a-f]/)) {n++} END {print n+0}' "$ACC" 2>/dev/null)
  case "$acnt" in ''|*[!0-9]*) acnt=0 ;; esac
  [ "$acnt" -gt 0 ] && gsum="${gsum:+$gsum
}[킷 드리프트·층 A] 커밋 게이트 디스패처 지문 등록 ${acnt}건(.claude/kit-drift-accepted.txt) — 유효 여부는 드리프트 대조가 판정"
fi
slug=$(printf '%s' "$proj" | sed 's#/#-#g')
marker="$HOME/.claude/.kit-drift-check${slug}"
[ -f "$marker" ] && [ "$(cat "$marker" 2>/dev/null)" = "$today" ] && finish "$gsec" "$gsum"
printf '%s' "$today" > "$marker" 2>/dev/null || true
# 레포명은 basename 의 제어문자(개행 포함)를 걷어 화면 한 줄을 지킨다.
rname=$(basename "$proj" | tr -d '[:cntrl:]')
# j2 <구분자> <앞> <뒤> — 둘 다 있으면 구분자로 잇고, 하나만 있으면 그것만.
j2() { if [ -n "$2" ] && [ -n "$3" ]; then printf '%s%s%s' "$2" "$1" "$3"; else printf '%s' "$2$3"; fi; }

# ── 레포 CLAUDE.md 폐기 문구 ── 빌트인 code-review 스킬 호출을 금지하던 옛 리뷰 절 문구(현행 문구 정본 = agent-scaffold CLAUDE.md.tmpl 의
# 「커밋 전 코드리뷰」 절). 파일은 grep 으로 읽기만 하고 줄 번호(숫자)만 낸다 — 줄 내용은 출력하지 않는다. 못 읽으면 건너뛴다.
# ponytail: OBS_RE 가 받는 말씨(`스킬 호출 금지`·`스킬 자체는 호출 금지`)에 맞는 줄을 잡고, 다른 말씨의 금지 문구는 못 본다
#   / 업그레이드 = 변형이 새로 보이면 OBS_RE 에 대안을 더한다.
OBS_RE='빌트인 `code-review` 스킬( 자체는)? 호출 금지'
osec=''; osum=''
if [ -f "$proj/CLAUDE.md" ]; then
  olines=$(LC_ALL=C grep -anE "$OBS_RE" "$proj/CLAUDE.md" 2>/dev/null | cut -d: -f1)
  case "$(printf '%s' "$olines" | tr '\n' ' ')" in *[!0-9\ ]*) olines='' ;; esac
  if [ -n "$olines" ]; then
    ocnt=$(cnt "$olines")
    olist=$(printf '%s\n' "$olines" | head -n 20 | paste -sd, -)
    [ "$ocnt" -gt 20 ] && olist="$olist 외"
    # ponytail: --builtin 지원 판정 = 레포 mark-review.sh 에 그 문자열이 있는지만 본다(주석 언급도 충족으로 친다)
    #   / 업그레이드 = `case` 분기 줄(`--builtin)`)을 찾는 정규식으로.
    if [ -f "$R/mark-review.sh" ] && grep -qF -- '--builtin' "$R/mark-review.sh" 2>/dev/null; then
      opre='전제 충족 — 이 레포 .claude/hooks/mark-review.sh 가 --builtin 을 지원한다'
    else
      opre='전제 미충족 — 이 레포 .claude/hooks/mark-review.sh 에 --builtin 이 없다: 훅 드리프트(mark-review.sh)를 킷 판으로 먼저 맞춘다'
    fi
    osec="[킷 규약 잔존] ${rname} CLAUDE.md ${olist}행 = 폐기된 리뷰 엔진 문구(빌트인 code-review 스킬 호출 금지).
 교체 정본 = ~/.claude/agent-scaffold/CLAUDE.md.tmpl 의 「커밋 전 코드리뷰」 절(레포 고유 값만 이 레포에 맞춘다).
 ${opre}.
 제안만 하고 사용자 승인 후 실행."
    osum="[킷 규약 잔존] ${rname}: CLAUDE.md 에 폐기된 리뷰 엔진 문구 ${ocnt}줄 — 처리하려면 \"CLAUDE.md 리뷰 절 교체 제안해\""
  fi
fi

# norm <파일> [제외 정규식] [보존 정규식] → 걸러 낸 본문의 md5. 기본 제외 = 층 B 규칙(# 주석·대문자 무공백 대입 줄).
#   보존 정규식이 있으면 제외에 걸려도 그 줄은 남긴다(층 A 의 본문 끝 표지 등).
# 해시 도구 = md5 -q, 없으면 md5sum — 둘을 한 묶음으로 받아 폴백도 파이프 입력을 해시한다.
NRE_B='^[[:space:]]*#|^[[:space:]]*[A-Z_]+='
NRE_A='^[[:space:]]*#'
NKEEP_A='^# claude-layer-a-'
EMPTY_MD5=d41d8cd98f00b204e9800998ecf8427e   # 빈 입력의 md5 — 읽을 수 없거나 걸러 낸 뒤 빈 파일
norm() {
  { if [ -n "${3:-}" ]; then awk -v d="$2" -v k="$3" '$0 ~ k || $0 !~ d' "$1"; else grep -vE "${2:-$NRE_B}" "$1"; fi; } 2>/dev/null \
    | { md5 -q 2>/dev/null || md5sum 2>/dev/null | cut -d' ' -f1; }
}
diffs=(); missing=(); extra=(); hashes=(); mhashes=()
# 승인된 차이 = 레포 .claude/kit-drift-accepted.txt 의 `<키> <킷 해시> <레포 해시>` 줄(# 뒤는 사유). 킷 쪽은 플레이스홀더가
# 치환 전이라 치환된 레포와 늘 다르다 — 의도된 차이는 지문으로 등록하고, 어느 한쪽이라도 바뀌면 지문이 어긋나 다시 보고된다.
# 자리표시자 정규화(2026-10-08): 킷 파일의 {{NAME}} 은 설치 때 레포 값으로 치환돼, 치환만 한 파일도 "로직 차이"로 떴다.
# 자리표시자가 든 킷 줄을 정규식(자리 = 공백·따옴표 없는 값)으로 만들어 레포 파일에서 줄 전체가 맞는 줄을 찾고 값을 뽑는다.
# 같은 이름이 줄마다 다른 값이면 정규화하지 않는다(보고 유지). 자리표시자가 없는 줄의 차이는 그대로 잡힌다.
read -r -d '' PH_PY <<'PY' || true
import re, sys
kit = open(sys.argv[1], encoding="utf-8", errors="replace").read().split("\n")
repo = open(sys.argv[2], encoding="utf-8", errors="replace").read().split("\n")
ph = re.compile(r"\{\{([A-Z_][A-Z0-9_]*)\}\}")
vals = {}
for line in kit:
    names = ph.findall(line)
    if not names:
        continue
    parts = ph.split(line)
    pat = "".join(re.escape(p) if i % 2 == 0 else r"([^\s'\"`]+)" for i, p in enumerate(parts))
    rx = re.compile(r"\A" + pat + r"\Z")
    cands = {m.groups() for m in (rx.match(r) for r in repo) if m}
    if len(cands) != 1:
        continue
    for n, v in zip(names, next(iter(cands))):
        if vals.setdefault(n, v) != v:
            sys.exit(3)
if not vals:
    sys.exit(4)
sys.stdout.write("\n".join(ph.sub(lambda m: vals.get(m.group(1), m.group(0)), l) for l in kit))
PY
logic_diff() {  # $1=키 $2=킷 파일 $3=레포 파일 [$4 $5 = norm 의 제외·보존 정규식] — 다르고 승인 지문도 없으면 diffs 에 싣는다
  local kh rh
  kh=$(norm "$2" "${@:4}"); rh=$(norm "$3" "${@:4}")
  [ "$kh" = "$rh" ] && return 0
  # 자리표시자를 레포 값으로 치환한 킷 사본이 레포와 같으면 차이 아님(지문 해시는 원래 킷 해시 그대로).
  if grep -qE '\{\{[A-Z_][A-Z0-9_]*\}\}' "$2" 2>/dev/null && command -v python3 >/dev/null 2>&1; then
    local sub; sub=$(mktemp "${TMPDIR:-/tmp}/kdc-sub.XXXXXX" 2>/dev/null) || sub=""
    if [ -n "$sub" ]; then
      if python3 -I -c "$PH_PY" "$2" "$3" > "$sub" 2>/dev/null && [ "$(norm "$sub" "${@:4}")" = "$rh" ]; then rm -f "$sub"; return 0; fi
      rm -f "$sub"
    fi
  fi
  # 레포 쪽이 빈 입력 해시(판독 불가·걸러 낸 뒤 빈 파일)면 승인 지문으로 통과시키지 않는다 — 서로 다른 빈 상태가 한 지문을 공유한다.
  [ "$rh" != "$EMPTY_MD5" ] && [ -f "$ACC" ] && awk -v k="$1" -v a="$kh" -v b="$rh" '$1==k && $2==a && $3==b {f=1} END {exit !f}' "$ACC" && return 0
  # 빈 입력 해시 지문은 위에서 승인되지 않으므로 등록 안내 줄에 그 사실을 붙인다.
  local why=''
  [ "$rh" = "$EMPTY_MD5" ] && why=' (등록 불가 — 레포 본문이 비었거나 읽을 수 없음: 킷 판으로 맞추거나 파일을 지우고 MISSING 으로 등록)'
  diffs+=("$1"); hashes+=("$1 $kh $rh$why")
}
# 의도적 미설치 = 같은 파일의 `<키> MISSING <킷 해시>` 줄. 키는 경로 허용 문자만, 해시는 hex 32자일 때만 인정하고
# 킷 파일 해시가 그 값과 같을 때만 "킷에만 있음"에서 뺀다 — 킷 쪽이 바뀌면 어긋나 다시 보고된다(지연 전파).
kit_only() {  # $1=키 $2=킷 파일 [$3 $4 = norm 의 제외·보존 정규식] — 승인 지문이 없으면 missing 에 싣고 등록용 지문을 모은다
  local kh
  kh=$(norm "$2" "${@:3}")
  [ -f "$ACC" ] && awk -v k="$1" -v h="$kh" '$1==k && $2=="MISSING" && $3==h && $1 ~ /^[A-Za-z0-9._\/-]+$/ && length($3)==32 && $3 !~ /[^0-9a-f]/ {f=1} END {exit !f}' "$ACC" && return 0
  missing+=("$1"); mhashes+=("$1 MISSING $kh")
}
# 모집단 = 훅 최상위 *.sh + lib/ 의 *.sh·*.py (lib 는 `lib/` 접두를 키로 — 최상위와 이름이 같아도 섞이지 않게).
#   .py 도 norm 의 제외 규칙(`#` 시작 줄 = 주석·shebang, 공백 없는 대문자 `NAME=` 줄)을 그대로 받는다 — `NAME = v` 꼴 대입은 비교에 남는다.
# ponytail: .py 에선 대문자 무공백 대입·여러 줄 호출 안 대문자 키워드 인자(`    DEBUG=True)`)·여러 줄 문자열 안 `#` 시작 줄도
#           비교에서 빠진다 / 업그레이드 = .py 전용 norm(python3 tokenize 로 COMMENT 토큰·shebang 만 제외)
for f in "$K"/*.sh "$K"/lib/*.sh "$K"/lib/*.py; do
  [ -f "$f" ] || continue
  b=${f#"$K"/}
  if [ -f "$R/$b" ]; then logic_diff "$b" "$f" "$R/$b"
  else kit_only "$b" "$f"; fi
done
for f in "$R"/*.sh "$R"/lib/*.sh "$R"/lib/*.py; do [ -f "$f" ] || continue; b=${f#"$R"/}; [ -f "$K/$b" ] || extra+=("$b"); done
# 모집단 = 워크플로(.js·.md) — 키는 `workflows/` 접두. 레포에 workflows 폴더가 없으면 설치 전이라 세지 않는다.
if [ -d "$KW" ] && [ -d "$RW" ]; then
  for f in "$KW"/*.js "$KW"/*.md; do
    [ -f "$f" ] || continue
    b=${f#"$KW"/}
    if [ -f "$RW/$b" ]; then logic_diff "workflows/$b" "$f" "$RW/$b"
    else kit_only "workflows/$b" "$f"; fi
  done
  for f in "$RW"/*.js "$RW"/*.md; do [ -f "$f" ] || continue; b=${f#"$RW"/}; [ -f "$KW/$b" ] || extra+=("workflows/$b"); done
fi
# 층 A = 커밋 게이트 디스패처(hooks/git/) + 설치 스크립트 — 레포에 hooks/git 폴더가 있을 때만(미설치 레포는 세지 않는다).
# 킷 쪽 모집단 = 이름 목록(킷 install-git-hooks.sh 의 names= 줄 + git-hooks.test.sh) — 폴더 글롭이 아니라서 라이브 편집 백업
# (*.bak-*)·gates.local 같은 잡파일이 킷 쪽 키가 되지 않는다. 정규화 = # 주석 줄만 제외, `# claude-layer-a-` 표지 줄은 보존.
# 레포 쪽 "레포에만 있음" = hooks/git 의 일반 파일 중 gates.local(레포별 게이트 목록)·*.bak*·*~ 를 뺀 것. 이름이 허용 문자
# ([A-Za-z0-9._-]) 밖이면 키로 싣지 않고 "이름 거부" 건수로 센다(제어문자·공백 이름이 출력 줄을 깨지 않게).
# ponytail: gates.local 내용(+/- 게이트)은 대조하지 않는다 — 기본 게이트를 빼는 줄은 git-hooks-check.sh 의 적용 요약으로만 보인다
#   / 업그레이드 = gates.local 의 - 줄 건수를 위 층 A 지문 등록 건수처럼 화면 요약에 상시 표시.
# ponytail: 대조 대상은 $proj/.claude 이고 스텁이 실행하는 본문은 <git common dir>/../.claude 다 — 서브모듈 등 둘이 갈리는
#   레포에선 실제 실행본을 못 본다(설치 상태는 install-git-hooks.sh --check 가 따로 판정) / 업그레이드 = common dir 기준 경로로 대조.
KS="$HOME/.claude/agent-scaffold/claude/scripts"
arej=0
if [ -d "$K/git" ] && [ -d "$R/git" ]; then
  anames=''
  for n in $(sed -n 's/^names="\([^"]*\)".*/\1/p' "$KS/install-git-hooks.sh" 2>/dev/null | head -n 1); do
    case "$n" in *[!a-z-]*) ;; *) anames="$anames $n" ;; esac
  done
  # ponytail: 킷 설치 스크립트가 없거나 names= 줄을 못 읽으면 아래 고정 목록으로 대조한다(설치 스크립트 쪽 이름 변경을 못 따라감)
  #   / 업그레이드 = 목록 판독 실패 자체를 보고 줄로.
  [ -n "$anames" ] || anames=' pre-commit pre-push pre-merge-commit'
  anames="$anames git-hooks.test.sh"
  for n in $anames; do
    [ -f "$K/git/$n" ] || continue
    if [ -f "$R/git/$n" ]; then logic_diff "git/$n" "$K/git/$n" "$R/git/$n" "$NRE_A" "$NKEEP_A"
    else kit_only "git/$n" "$K/git/$n" "$NRE_A" "$NKEEP_A"; fi
  done
  for f in "$R"/git/*; do
    [ -f "$f" ] || continue
    b=${f#"$R"/git/}
    case "$b" in gates.local|*.bak*|*~) continue ;; esac
    case "$b" in *[!A-Za-z0-9._-]*) arej=$((arej + 1)); continue ;; esac
    case " $anames " in *" $b "*) [ -f "$K/git/$b" ] && continue ;; esac
    extra+=("git/$b")
  done
  if [ -f "$KS/install-git-hooks.sh" ]; then
    if [ -f "$proj/.claude/scripts/install-git-hooks.sh" ]; then
      logic_diff scripts/install-git-hooks.sh "$KS/install-git-hooks.sh" "$proj/.claude/scripts/install-git-hooks.sh" "$NRE_A" "$NKEEP_A"
    else kit_only scripts/install-git-hooks.sh "$KS/install-git-hooks.sh" "$NRE_A" "$NKEEP_A"; fi
  fi
fi
[ ${#diffs[@]} -eq 0 ] && [ ${#missing[@]} -eq 0 ] && [ ${#extra[@]} -eq 0 ] && [ "$arej" -eq 0 ] \
  && finish "$(j2 $'\n\n' "$osec" "$gsec")" "$(j2 $'\n' "$osum" "$gsum")"

join() { local IFS=' '; echo "$*"; }
# 킷 운영 안내(큐·라이브 scaffold)는 킷 운영 파일이 있는 설치에서만 낸다 — 없으면(공개 스냅샷 등) 일반 문구.
if [ -f "$KITROOT/scripts/live-edit.sh" ]; then
  g1='이 레포는 이 세션이 맞추고, 레포가 개선판이면 킷(라이브 scaffold) 쪽 반영 후보는 큐 ~/.claude/kit-candidates.md 에 한 줄'
  g3='스택 불문이면 전역(라이브 ~/.claude/hooks·settings), 동일 스택 공유면 라이브 scaffold 반영 후보 — 고쳤거나 정했으면 큐에 한 줄(줄 형식 = YYYY-MM-DD | <레포> | <층·경로> | <내용>)'
else
  g1='킷이 정본이면 레포 갱신, 레포가 개선판이면 킷 갱신'
  g3='스택 불문이면 전역으로, 동일 스택 공유면 킷으로 승격 후보'
fi
# 층 A 키(git/·scripts/install-git-hooks.sh)가 로직 차이·킷에만에 있으면 맞추는 순서 안내를 붙인다(복사 절차 원문은 정본을 가리킨다).
la=''
for k in "${diffs[@]}" "${missing[@]}"; do case "$k" in git/*|scripts/install-git-hooks.sh) la=1 ;; esac; done
lasec=''
[ -n "$la" ] && lasec="
 ④층 A(git/·scripts/install-git-hooks.sh = 커밋 게이트 디스패처·설치 스크립트)를 킷 판으로 맞출 땐 이 순서로(킷 원본 = ~/.claude/agent-scaffold/claude/hooks/… · ~/.claude/agent-scaffold/claude/scripts/ · 복사 절차 정본 = bootstrap-project SKILL 의 층 A 설치 항목과 git-hooks-check.sh 의 gates.local 안내):
   1) 레포가 기본 GATES 에 직접 더한 게이트가 있으면 그 .claude/hooks/<게이트>.sh 머리 10줄에 게이트 표지 줄('# 커밋 내용 게이트(층 A' 로 시작)을 먼저 넣는다
   2) lib/gates-local.sh 를 킷 판으로
   3) 디스패처에 직접 고쳤던 게이트 차이를 .claude/hooks/git/gates.local 의 +<게이트>·-<게이트> 줄로 옮긴다(형식 정본 = lib/gates-local.sh 머리말)
   4) git/ 디스패처를 킷 판으로 — git-hooks.test.sh 의 {{MODULE_*}} 는 이 레포 설치 때 정한 모듈 디렉터리명(루트 pom.xml <modules> — bootstrap-project SKILL 의 자리표시자 표)으로 치환
   5) CLAUDECODE=1 bash .claude/hooks/git/pre-commit --gates-local 로 적용 요약(추가·제외)을 확인
   6) bash .claude/hooks/git/git-hooks.test.sh 초록
   install-git-hooks.sh 가 바뀌었으면 bash .claude/scripts/install-git-hooks.sh --check → 재설치(bash .claude/scripts/install-git-hooks.sh). 킷 판으로 맞추지 않기로 정했으면 사용자 승인 후 지문 등록 — 등록한 층 A 지문 건수는 세션마다 화면 요약에 남는다."
rejn=''
[ "$arej" -gt 0 ] && rejn=" · 이름 거부 ${arej}"
ctx="[킷 드리프트] $(basename "$proj") ↔ agent-scaffold 훅·워크플로·층 A 대조(층 B 훅·워크플로 = 설정값 줄·# 주석 제외 / 층 A git/·install 스크립트 = # 주석만 제외, 표지 줄은 비교):
 로직 차이 ${#diffs[@]}: $(join "${diffs[@]}")
 킷에만 있음 ${#missing[@]}: $(join "${missing[@]}")
 레포에만 있음 ${#extra[@]}: $(join "${extra[@]}")${rejn:+${rejn}(층 A hooks/git 의 허용 문자 밖 파일명 — 이름을 고치거나 지운다)}
착수 전에 사용자에게 방향을 제안하라(지연 전파 원칙 — 이 레포에서 실제 작업할 때만 맞춘다, 다른 레포는 건드리지 않는다):
 ①로직 차이 = 킷의 플레이스홀더를 레포 값으로 치환한 뒤 diff 로 실차이를 본다 → 실차이면 최신 쪽으로 통일(${g1}) / 치환·스크럽·레포 전용 차이뿐이면 사용자 승인 후 아래 지문 줄을 ${ACC#"$proj"/} 에 \`# 사유\` 와 함께 등록(다음부터 조용해지고, 한쪽이 바뀌면 다시 뜬다).
 ②킷에만 있음 = 이 레포에 필요한지 판정(스택·팀 방침 격리 항목이면 미설치가 정답일 수 있다) → 의도적 미설치로 정했으면 사용자 승인 후 아래 MISSING 지문 줄을 같은 파일에 \`# 사유\` 와 함께 등록(킷 파일이 바뀌면 다시 뜬다).
 ③레포에만 있음 = ${g3}. 도메인 전용이면 그대로.${lasec}
 제안만 하고 사용자 승인 후 실행.
 로직 차이 지문(키 킷해시 레포해시):
$(printf '  %s\n' "${hashes[@]}")
 킷에만 있음 지문(키 MISSING 킷해시):
$(printf '  %s\n' "${mhashes[@]}")"
ctx=$(j2 $'\n\n' "$ctx" "$(j2 $'\n\n' "$osec" "$gsec")")
msg="[킷 드리프트] ${rname}: 로직 차이 ${#diffs[@]} · 킷에만 ${#missing[@]} · 레포에만 ${#extra[@]}${rejn} — $NEXT"
msg=$(j2 $'\n' "$msg" "$(j2 $'\n' "$osum" "$gsum")")
finish "$ctx" "$msg"
