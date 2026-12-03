#!/usr/bin/env bash
# 공용 라이브러리 — 층 A pre-commit 디스패처(.claude/hooks/git/pre-commit)의 레포별 게이트 목록 파일 gates.local 판독.
# 디스패처(커밋 모드)가 source 해 게이트 목록을 정한다. SessionStart 점검(git-hooks-check.sh)은 디스패처의
# --gates-local 모드로 같은 판독 결과의 요약을 받는다.
#
# 형식(한 줄에 하나): `+<게이트>` = 추가 · `-<게이트>` = 기본 목록에서 제외 · `#` 로 시작하는 줄·빈 줄은 무시.
#   CRLF 줄 끝은 받는다. 마지막 줄에 개행이 없어도 읽는다. BOM 은 오류다.
#   이름 = ^[A-Za-z0-9][A-Za-z0-9_-]*$ (경로 구분자·점 없음 — 게이트 경로는 <게이트 폴더>/<이름>.sh 로만 정해진다).
#   `+` = 그 파일이 있고 머리 10줄 안에 게이트 표지 줄(GL_MARK 로 시작)이 있어야 한다 — 합성 커밋 입력을 받는 게이트만 받는다.
#   `-` = 기본 목록에 있는 이름이어야 하고, GL_FIXED 는 뺄 수 없다. 같은 이름을 + 와 - 에 함께 쓰면 오류다.
# 실행 순서 = + 목록(적은 순서) → 기본 목록에서 - 를 뺀 나머지. 중복은 처음 것만 남긴다.
#
# 사용: gates_local_read <목록 파일> <게이트 폴더> <기본 게이트(공백 구분)>
#   rc 0 = GL_GATES(실행 순서) · GL_ADD · GL_DEL(실제 적용된 추가·제외) 설정. 파일이 없으면 GL_GATES = 기본, 나머지 빈 값.
#   rc 1 = 판정 불가 — GL_ERR 에 줄 번호와 사유(줄 원문은 싣지 않는다). 호출부는 커밋을 막는다(fail-closed).
# ponytail: 에이전트가 Edit·Write 로 gates.local 을 쓰는 것 자체는 막지 못한다(제외 불가 게이트·적용 요약 출력으로 드러낼 뿐)
#   / 업그레이드 = Write|Edit PreToolUse 에서 .claude/hooks/git/ 편집 ask.

GL_FIXED="secret-commit-guard sql-staging-guard"
GL_MARK='# 커밋 내용 게이트(층 A'

gates_local_read() {
  local LC_ALL=C
  local f="$1" dir="$2" def="$3" n=0 l op name add="" del="" out="" g
  GL_GATES="$def"; GL_ADD=""; GL_DEL=""; GL_ERR=""
  [ -e "$f" ] || [ -L "$f" ] || return 0
  if [ ! -f "$f" ] || [ -p "$f" ] || [ ! -r "$f" ]; then
    GL_ERR="일반 파일이 아니거나 읽을 수 없음"; return 1
  fi
  if [ "$(head -c 3 "$f" | od -An -tx1 | tr -d ' \n')" = efbbbf ]; then
    GL_ERR="1행: BOM 이 있음(BOM 없는 UTF-8·ASCII 로 저장)"; return 1
  fi
  while IFS= read -r l || [ -n "$l" ]; do
    n=$((n + 1))
    l="${l%$'\r'}"
    case "$l" in '#'*) continue ;; esac
    [[ "$l" =~ ^[[:space:]]*$ ]] && continue
    op="${l:0:1}"; name="${l:1}"
    case "$op" in
      +|-) ;;
      *) GL_ERR="${n}행: 접두가 + 또는 - 가 아님"; return 1 ;;
    esac
    if ! [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]]; then
      GL_ERR="${n}행: 게이트 이름 형식 아님(영숫자로 시작, 영숫자·_·- 로만)"; return 1
    fi
    if [ "$op" = + ]; then
      [ -f "$dir/$name.sh" ] || { GL_ERR="${n}행: 게이트 파일 없음($name.sh)"; return 1; }
      head -n 10 "$dir/$name.sh" | grep -qF -- "$GL_MARK" \
        || { GL_ERR="${n}행: 게이트 표지 없음($name.sh 머리 10줄에 '$GL_MARK' 로 시작하는 주석 줄이 있어야 한다)"; return 1; }
      add="$add $name"
    else
      case " $GL_FIXED " in *" $name "*) GL_ERR="${n}행: 제외 불가 게이트($name)"; return 1 ;; esac
      case " $def " in *" $name "*) ;; *) GL_ERR="${n}행: 기본 게이트가 아님($name)"; return 1 ;; esac
      del="$del $name"
    fi
  done < "$f"
  for g in $add; do
    case " $del " in *" $g "*) GL_ERR="같은 게이트를 + 와 - 에 함께 씀($g)"; return 1 ;; esac
  done
  for g in $add $def; do
    case " $del " in *" $g "*) continue ;; esac
    case " $out " in *" $g "*) ;; *) out="$out $g" ;; esac
  done
  GL_GATES="${out# }"; GL_ADD="${add# }"; GL_DEL="${del# }"
  return 0
}
