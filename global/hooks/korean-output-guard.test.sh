#!/usr/bin/env bash
# korean-output-guard.sh 계약 테스트 — 영어만 줄 차단 · 한국어+식별자 통과 · 코드블록·인라인·경로 무시 ·
# 마지막 실사용자 메시지 이전 텍스트 무시 · 그 턴의 마지막 text 블록(최종 답변)만 판정 · last_assistant_message 우선·폴백 ·
# 표·인용 줄 제외 · 키: 값 줄은 값만 판정 · 키워드 옵트아웃 없음(reason 안내) · 줄머리 ```·~~~ 펜스·들여쓴 코드 제외 · thinking/tool_use 무시 · stop_hook_active 통과 · 실패 계약(fail-open).
# 실행: bash ~/.claude/hooks/korean-output-guard.test.sh   (python3 필요 — 없으면 rc 2)
# 격리: mktemp 아래 합성 transcript 만 쓴다.
# 반증 예고: 한글 검사를 빼면 T2(한국어+식별자)가 block 으로, 펜스 제거를 빼면 T3 이 block 으로,
#   stop_hook_active 분기를 빼면 T5 가 block 으로, 사용자 경계 초기화를 빼면 T7 이 block 으로,
#   마지막 text 블록 하나로 좁히기를 빼면(그 턴 text 전부 판정) T14 가 block 으로, last_assistant_message 를 무시하면
#   T17·T18·T28 이, 표·인용 제외를 빼면 T20·T21 이, 키: 값 줄을 통째로 빼면 T22b 가, 사용자 메시지 키워드로 통과시키면
#   T24 가, reason 의 영어 요청 예외 문구를 빼면 T25 가, ~~~ 펜스 제거를 빼면 T29 가, 들여쓴 코드 제외를 빼면 T30·T31 이,
#   펜스를 문장 중간에서도 열면 T32 가, JSON 줄 제외를 빼면 T33 이, language 확인을 빼면 T34·T35 가, 목록 표지 뒤 펜스를
#   못 열면 T36 이, 펜스 길이 대조를 빼면 T37 이 깨진다.
set -u
SRC="$(cd "$(dirname "$0")" && pwd)"
HOOK="$SRC/korean-output-guard.sh"
command -v python3 >/dev/null 2>&1 || { echo "전제 도구 없음(python3) — 실행하지 않았다"; exit 2; }
TMP=$(mktemp -d "${TMPDIR:-/tmp}/korean-guard.XXXXXX") || exit 2
trap 'rm -rf "$TMP"' EXIT
PASS=0; FAIL=0
mkdir -p "$TMP/cfg-ko" "$TMP/cfg-en"
printf '{"language":"korean"}' > "$TMP/cfg-ko/settings.json"
printf '{"language":"english"}' > "$TMP/cfg-en/settings.json"
export CLAUDE_CONFIG_DIR="$TMP/cfg-ko"   # 판정은 settings language=korean 일 때만 — 기본 시험은 korean 설정으로

# $1 = 파일, 나머지 = "role|kind|text" 레코드(kind = text/thinking/tool_use/tool_result)
mk() {
  local f="$1"; shift
  python3 -I - "$f" "$@" <<'PYEOF'
import json, sys
out = open(sys.argv[1], "w", encoding="utf-8")
for spec in sys.argv[2:]:
    role, kind, text = spec.split("|", 2)
    text = text.replace("\\n", "\n")
    if kind == "text":
        block = {"type": "text", "text": text}
    elif kind == "thinking":
        block = {"type": "thinking", "thinking": text}
    elif kind == "tool_use":
        block = {"type": "tool_use", "name": "Bash", "input": {"command": text}}
    else:
        block = {"type": "tool_result", "content": text}
    out.write(json.dumps({"type": role, "message": {"role": role, "content": [block]}}, ensure_ascii=False) + "\n")
PYEOF
}
run() { # $1 = stdin JSON → stdout
  printf '%s' "$1" | bash "$HOOK"
}
check() { # $1 이름 $2 기대(block|pass) $3 출력 $4 rc
  local got=pass
  case "$3" in *'"decision": "block"'*) got=block;; esac
  if [ "$4" = 0 ] && [ "$got" = "$2" ]; then PASS=$((PASS+1)); echo "  PASS $1"
  else FAIL=$((FAIL+1)); echo "  FAIL $1 << 기대=$2 실제=$got rc=$4"; fi
}
J() { printf '{"transcript_path":"%s","stop_hook_active":%s}' "$1" "${2:-false}"; }
JM() { # $1 = transcript 경로 $2 = last_assistant_message(문자열)
  python3 -I -c 'import json,sys; print(json.dumps({"transcript_path":sys.argv[1],"stop_hook_active":False,"last_assistant_message":sys.argv[2]}))' "$1" "$2"
}

f="$TMP/t1.jsonl"; mk "$f" "user|text|요청" "assistant|text|Now checking the recipient card markup and publisher source."
o=$(run "$(J "$f")"); check "T1 영어만 줄 = block" block "$o" $?
case "$o" in *"Now checking the recipient card markup"*) PASS=$((PASS+1)); echo "  PASS T1b 위반 줄 인용";; *) FAIL=$((FAIL+1)); echo "  FAIL T1b 위반 줄 인용 << $o";; esac

f="$TMP/t2.jsonl"; mk "$f" "user|text|요청" "assistant|text|selectOrderList 에 phoneNo 를 추가하고 OrderSummary DTO 도 고칩니다."
o=$(run "$(J "$f")"); check "T2 한국어+식별자 = 통과" pass "$o" $?

f="$TMP/t3.jsonl"; mk "$f" "user|text|요청" "assistant|text|예시입니다.\n\`\`\`\nThis is an English code block line here\n\`\`\`\n그리고 \`run this English command now please\` 입니다."
o=$(run "$(J "$f")"); check "T3 코드블록·인라인 안 영어 = 통과" pass "$o" $?

f="$TMP/t4.jsonl"; mk "$f" "user|text|요청" "assistant|text|경로 정리\napp-core/src/main/java/com/example/core/X.java https://example.com/a/b/c/d"
o=$(run "$(J "$f")"); check "T4 경로·URL 만 있는 줄 = 통과" pass "$o" $?

f="$TMP/t1.jsonl"
o=$(run "$(J "$f" true)"); check "T5 stop_hook_active true = 통과" pass "$o" $?

f="$TMP/t6.jsonl"; mk "$f" "user|text|요청" "assistant|thinking|I will now check all of the files" "assistant|tool_use|grep this English command line here" "user|tool_result|Some English output from the tool here" "assistant|text|확인했습니다."
o=$(run "$(J "$f")"); check "T6 thinking·tool_use·tool_result 의 영어 = 무시" pass "$o" $?

f="$TMP/t7.jsonl"; mk "$f" "user|text|첫 요청" "assistant|text|This old English sentence was before the user." "user|text|두번째 요청" "assistant|text|이번 답은 한국어입니다."
o=$(run "$(J "$f")"); check "T7 마지막 사용자 메시지 이전 텍스트 = 무시" pass "$o" $?

f="$TMP/t8.jsonl"; mk "$f" "user|text|요청" "assistant|text|Fine ok yes"
o=$(run "$(J "$f")"); check "T8 영어 단어 3개 이하 = 통과" pass "$o" $?

o=$(run '{not json'); check "T9 깨진 JSON = 통과(fail-open)" pass "$o" $?
o=$(run "$(J "$TMP/none.jsonl")"); check "T10 transcript 없음 = 통과" pass "$o" $?
o=$(run "$(J "$TMP")"); check "T11 transcript 가 디렉터리 = 통과" pass "$o" $?
o=$(run '{"stop_hook_active":false}'); check "T12 transcript_path 키 없음 = 통과" pass "$o" $?
printf 'garbage\n{"type":"assistant"}\n' > "$TMP/t13.jsonl"
o=$(run "$(J "$TMP/t13.jsonl")"); check "T13 깨진 transcript 줄 = 통과" pass "$o" $?

f="$TMP/t14.jsonl"; mk "$f" "user|text|요청" "assistant|text|Now checking the recipient card markup first." "assistant|tool_use|grep -n x y" "user|tool_result|ok" "assistant|text|확인했고 수정했습니다."
o=$(run "$(J "$f")"); check "T14 중간 이음말 영어 + 마지막 text 한국어 = 통과" pass "$o" $?

f="$TMP/t15.jsonl"; mk "$f" "user|text|요청" "assistant|text|먼저 파일을 확인합니다." "assistant|tool_use|grep -n x y" "user|tool_result|ok" "assistant|text|All the files were checked and fixed now."
o=$(run "$(J "$f")"); check "T15 마지막 text 영어 = block" block "$o" $?

f="$TMP/t16.jsonl"; mk "$f" "user|text|요청" "assistant|text|먼저 확인합니다." "assistant|text|The final answer is written in English here." "assistant|tool_use|grep -n x y" "user|tool_result|ok"
o=$(run "$(J "$f")"); check "T16 마지막 text 뒤 tool_use 만 = 마지막 text(영어) 기준 block" block "$o" $?

# ── last_assistant_message 우선 · 폴백
f="$TMP/t17.jsonl"; mk "$f" "user|text|요청" "assistant|text|The transcript answer is English only here."
o=$(run "$(JM "$f" "최종 답변은 한국어입니다.")"); check "T17 필드 한국어 = transcript 영어 무시 통과" pass "$o" $?
f="$TMP/t18.jsonl"; mk "$f" "user|text|요청" "assistant|text|transcript 답은 한국어입니다."
o=$(run "$(JM "$f" "The final answer field is English only.")"); check "T18 필드 영어 = transcript 한국어 무시 block" block "$o" $?
f="$TMP/t19.jsonl"; mk "$f" "user|text|요청" "assistant|text|The transcript answer is English only here."
o=$(run "$(printf '{"transcript_path":"%s","stop_hook_active":false,"last_assistant_message":123}' "$f")"); check "T19 필드가 문자열 아님 = transcript 폴백 block" block "$o" $?

# ── 산문 아닌 줄 제외 · 일반 영어 문장은 차단 유지
f="$TMP/t20.jsonl"; mk "$f" "user|text|요청" "assistant|text|결과 표입니다.\n| Test suite name here | all tests passed fine |"
o=$(run "$(J "$f")"); check "T20 표 줄 = 통과" pass "$o" $?
f="$TMP/t21.jsonl"; mk "$f" "user|text|요청" "assistant|text|원문 인용입니다.\n> This is a quoted English sentence here."
o=$(run "$(J "$f")"); check "T21 인용 줄 = 통과" pass "$o" $?
f="$TMP/t22.jsonl"; mk "$f" "user|text|요청" "assistant|text|결과입니다.\nTests run: 16, Passed: 16, Failed: 0"
o=$(run "$(J "$f")"); check "T22 키: 값 줄(값이 산문 아님) = 통과" pass "$o" $?
f="$TMP/t22b.jsonl"; mk "$f" "user|text|요청" "assistant|text|원인입니다.\nRoot cause: the regex drops every line after the fence here."
o=$(run "$(J "$f")"); check "T22b 키: 값 줄의 값이 영어 문장 = block" block "$o" $?
f="$TMP/t23.jsonl"; mk "$f" "user|text|요청" "assistant|text|결과입니다.\nThis plain English sentence must still be blocked."
o=$(run "$(J "$f")"); check "T23 일반 영어 문장 = block 유지" block "$o" $?

# ── 영어 요청은 훅이 가려내지 않는다(키워드 옵트아웃 없음) — reason 이 예외를 안내한다
f="$TMP/t24.jsonl"; mk "$f" "user|text|왜 또 영어로 답했어?" "assistant|text|Here is the answer written in English."
o=$(run "$(J "$f")"); check "T24 불만 문구(영어) + 영어 답 = block" block "$o" $?
o=$(run "$(JM "$TMP/none.jsonl" "Here is the answer written in English.")")
case "$o" in *"영어 출력을 요청했으면 다시 쓰지 말고 그대로 멈춰라"*) PASS=$((PASS+1)); echo "  PASS T25 reason 에 영어 요청 예외 문구";; *) FAIL=$((FAIL+1)); echo "  FAIL T25 reason 에 영어 요청 예외 문구 << $o";; esac
f="$TMP/t26.jsonl"; mk "$f" "user|text|요청 정리해줘" "assistant|text|Here is the answer written in English."
o=$(run "$(J "$f")"); check "T26 일반 요청 + 영어 답 = block" block "$o" $?
f="$TMP/t27.jsonl"; mk "$f" "user|text|<task-notification>Summary written in English here</task-notification>" "assistant|text|Here is the answer written in English."
o=$(run "$(J "$f")"); check "T27 task-notification 안 English + 영어 답 = block" block "$o" $?
o=$(run "$(JM "$TMP/none.jsonl" "Here is the answer written in English.")"); check "T28 transcript 없음 + 필드 영어 = 필드 판정 block" block "$o" $?

# ── 코드 블록 제거 확장
f="$TMP/t29.jsonl"; mk "$f" "user|text|요청" "assistant|text|예시입니다.\n~~~\nThis is an English code block line here\n~~~"
o=$(run "$(J "$f")"); check "T29 ~~~ 펜스 안 영어 = 통과" pass "$o" $?
f="$TMP/t30.jsonl"; mk "$f" "user|text|요청" "assistant|text|예시입니다.\n    This is an indented English code line here"
o=$(run "$(J "$f")"); check "T30 4칸 들여쓴 코드 = 통과" pass "$o" $?
f="$TMP/t31.jsonl"; mk "$f" "user|text|요청" "assistant|text|예시입니다.\n$(printf '\t')This is a tab indented English code line"
o=$(run "$(J "$f")"); check "T31 탭 들여쓴 코드 = 통과" pass "$o" $?
f="$TMP/t32.jsonl"; mk "$f" "user|text|요청" "assistant|text|설명: 펜스는 \`\`\` 로 시작합니다.\nThis English sentence follows the inline fence mention."
o=$(run "$(J "$f")"); check "T32 문장 중간 \`\`\` 는 펜스를 열지 않음 = 다음 줄 영어 block" block "$o" $?
o=$(run "$(JM "$TMP/none.jsonl" "$(printf '결과입니다.\n{"file": "a.sh", "summary": "The regex drops lines here"}')")"); check "T33 JSON 줄 = 통과" pass "$o" $?
o=$(run "$(JM "$TMP/none.jsonl" "$(printf '결과입니다.\nfile a.sh summary The regex drops lines here')")"); check "T33b 같은 내용의 비JSON 줄 = block(T33 대조군)" block "$o" $?

# ── settings language 확인 · 펜스 확장
o=$(CLAUDE_CONFIG_DIR="$TMP/cfg-en" run "$(JM "$TMP/none.jsonl" "Here is the answer written in English.")"); check "T34 language=english = 통과" pass "$o" $?
o=$(CLAUDE_CONFIG_DIR="$TMP/none-cfg" run "$(JM "$TMP/none.jsonl" "Here is the answer written in English.")"); check "T35 settings 없음 = 통과" pass "$o" $?
o=$(run "$(JM "$TMP/none.jsonl" "$(printf '목록입니다.\n1. ```\n   Some English code text goes here\n   ```\n끝.')")"); check "T36 목록 표지 뒤 펜스 안 영어 = 통과" pass "$o" $?
o=$(run "$(JM "$TMP/none.jsonl" "$(printf '예시입니다.\n````\n```\nThis inner English code line is here\n```\n````\n끝.')")"); check "T37 4백틱 바깥 펜스 안 3백틱 = 통과" pass "$o" $?
echo "Tests run: $((PASS+FAIL)), Passed: $PASS, Failed: $FAIL"
[ "$FAIL" = 0 ]
