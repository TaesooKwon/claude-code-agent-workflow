#!/usr/bin/env bash
# Stop 훅(전역) — 출력 언어 게이트(차단형) · 근거 = settings `"language": "korean"`(모든 세션에 한국어 응답 지시가 실린다).
#
# 판정 대상: stdin 의 `last_assistant_message`(문자열일 때 — 그 턴의 최종 답변). 없거나 문자열이 아니면 폴백 =
#   transcript 에서 마지막 실사용자 메시지(문자열 내용 또는 text 블록이 있는 user 레코드 — tool_result 만 있는
#   레코드·isMeta·사이드체인 제외) 이후의 assistant `text` 블록 중 마지막 하나. 도구 호출 사이 이음말·thinking·
#   tool_use 입력은 판정하지 않는다.
#   transcript 는 이 폴백에만 읽는다.
# 위반: 펜스 코드블록(줄머리의 ``` · ~~~ 로 열고 줄머리의 같은 펜스로 닫음 — 닫히지 않으면 끝까지)을 걷어낸 뒤
#   (목록 표지 뒤 펜스 포함 · 백틱·물결 3개 이상, 여는 펜스 이상 길이로 닫음) 줄마다 — 들여쓴 코드(4칸 이상 공백·탭으로 시작)·표 줄(`|` 시작)·인용 줄(`>` 시작)·JSON 줄(`{`·`[`·`"` 시작)은 빼고, `키: 값` 줄(줄머리가
#   라틴 단어 1~3개 + `: `)은 값 부분만 대상으로 삼아, 백틱 인라인·URL·경로 토큰을 지운 나머지가 라틴 알파벳 단어
#   4개 이상이면서 한글 0자면 위반 → {"decision":"block"} + 위반 줄 앞 80자(최대 3개).
#   사용자가 영어 출력을 요청한 턴은 훅이 가려내지 않는다 — reason 이 그때는 다시 쓰지 말고 멈추라고 안내하고,
#   두 번째 Stop 은 stop_hook_active 로 통과한다.
# 적용 조건: `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json` 의 language 값에 korean 이 들어 있을 때만 판정한다(없거나 못 읽으면 통과).
# ponytail: 프로젝트 settings 의 language 덮어쓰기는 보지 않는다 / 업그레이드 = cwd 의 .claude/settings*.json 병합
# ponytail: stop_hook_active 는 다른 Stop 훅의 차단 뒤에도 true 라 그 턴의 영어 답은 통과한다 / 업그레이드 = transcript 꼬리에서 이 훅의 마지막 차단 여부 확인
# ponytail: 비대화 실행(claude -p)도 가려내지 않아 차단 뒤 다시 쓴 답이 결과가 된다 / 업그레이드 = 대화형 여부를 주는 입력 필드가 확인되면 그때 통과
# 무한 차단 방지: stdin 의 stop_hook_active 가 true 면 판정하지 않고 통과한다.
# 실패 계약: stdin 파싱 실패·판정 대상 없음(필드 없음 + transcript 없음/일반 파일 아님/읽기 오류)·python3 부재 =
#   통과(exit 0) — 이 훅의 오류가 전면 차단이 되지 않게 한다(fail-open).
# 출력 범위: 위반 줄 인용(80자 절단) 외에 답변·transcript 내용을 출력·저장하지 않는다.
# 의존: bash + python3 표준 라이브러리(-I). jq 를 쓰지 않는다.
# 테스트: bash ~/.claude/hooks/korean-output-guard.test.sh
command -v python3 >/dev/null 2>&1 || exit 0
read -r -d '' PY <<'PYEOF'
import json, os, re, sys

HANGUL = re.compile(r"[가-힣ㄱ-ㆎ]")
KEY_VALUE = re.compile(r"[A-Za-z][\w'-]*(?: [A-Za-z][\w'-]*){0,2}: ")   # 줄머리 라틴 단어 1~3개 + ": "

def scan(path):
    """transcript → 마지막 실사용자 메시지 이후 마지막 assistant text | None."""
    last = None
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            try:
                rec = json.loads(line)
            except Exception:
                continue
            if not isinstance(rec, dict) or rec.get("isSidechain") or rec.get("isMeta"):
                continue
            kind = rec.get("type")
            msg = rec.get("message")
            if not isinstance(msg, dict):
                continue
            content = msg.get("content")
            if kind == "user":
                if isinstance(content, str) or (isinstance(content, list) and any(
                        isinstance(b, dict) and b.get("type") == "text" for b in content)):
                    last = None                         # 실사용자 메시지 — 그 이후만 본다
            elif kind == "assistant" and isinstance(content, list):
                for b in content:
                    if isinstance(b, dict) and b.get("type") == "text" and isinstance(b.get("text"), str):
                        last = b["text"]                # 마지막 text 블록만 남긴다(최종 답변)
    return last

def violations(t):
    bad = []
    t = re.sub(r"^[ \t]*(?:(?:[-*+]|\d+[.)])[ \t]+)?(`{3,}|~{3,}).*?(^[ \t]*\1|\Z)", "\n", t, flags=re.S | re.M)  # 줄머리(목록 표지 뒤 포함) 펜스 — 여는 펜스 이상 길이로 닫힘(닫히지 않은 꼬리 포함)
    for ln in t.splitlines():
        if re.match(r"(?: {4}|\t)", ln):                    # 들여쓴 코드
            continue
        raw = ln.strip()
        if not raw or raw[0] in "|>{[\"":
            continue                                        # 표·인용·JSON 줄
        kv = KEY_VALUE.match(raw)
        if kv:
            raw = raw[kv.end():]                            # 키: 값 — 값 부분만 판정
        if HANGUL.search(raw):
            continue
        s = re.sub(r"`[^`\n]*`", " ", raw)                  # 백틱 인라인
        s = re.sub(r"https?://\S+", " ", s)                 # URL
        s = re.sub(r"(?<!\S)[~.]?[\w.@-]*/[\w./@:-]*", " ", s)  # 경로 토큰(슬래시 포함)
        if len(re.findall(r"[A-Za-z][A-Za-z'-]*", s)) >= 4:
            bad.append(s.strip()[:80])
    return bad

def korean_configured():
    base = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")
    try:
        with open(os.path.join(base, "settings.json"), encoding="utf-8") as fh:
            lang = json.load(fh).get("language")
    except Exception:
        return False
    return isinstance(lang, str) and "korean" in lang.lower()

def main():
    try:
        data = json.loads(sys.stdin.read())
    except Exception:
        return
    if not isinstance(data, dict) or data.get("stop_hook_active") is True or not korean_configured():
        return
    target = data.get("last_assistant_message")
    if not isinstance(target, str):                     # 폴백 = transcript 마지막 text
        path = data.get("transcript_path")
        if not isinstance(path, str) or not path or not os.path.isfile(path):
            return
        target = scan(path)
    if not isinstance(target, str):
        return
    bad = violations(target)
    if not bad:
        return
    reason = ("[korean-output-guard] 출력 언어(settings language = korean) 위반 — 한국어가 없는 영어 문장이 출력됐다:\n"
              + "\n".join("  · " + b for b in bad[:3])
              + "\n한국어로 다시 써라(코드·식별자·경로·명령은 원문)."
              + " 단, 사용자가 이 턴에 영어 출력을 요청했으면 다시 쓰지 말고 그대로 멈춰라.")
    print(json.dumps({"decision": "block", "reason": reason}, ensure_ascii=False))

try:
    main()
except Exception:
    pass
PYEOF
python3 -I -c "$PY" 2>/dev/null
exit 0
