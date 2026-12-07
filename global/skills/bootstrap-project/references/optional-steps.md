# bootstrap-project — 선택 단계

본문 `SKILL.md` 「설치 절차」에서 해당 선택 단계를 쓸 때 연다.

## new-screen

   - `agent-scaffold/claude/skills/new-screen/` → `.claude/skills/new-screen/` (선택 — CRUD 스캐폴드 생성기를 쓸 경우). 복사 후 **REEXTRACT 채움 필수**: `scaffold_crud.py` 상단 CONFIG(`MODULE_CORE`·`MODULE_ADMIN`·`PKG_PATH_*`·`UUID_UTIL_NAME`·`JS_NS`)와 `templates/*.tmpl`의 `{{...}}`(`{{PKG_CORE}}`·`{{PKG_ADMIN}}`·`{{UUID_UTIL_FQN}}`·`{{JS_NS}}`·`{{BASE_CONTROLLER_FQN}}`·`{{BASE_SEARCH_VO_FQN}}`·`{{SITE_HELPER_FQN}}`)를 대상 레포 실측(모듈 디렉터리·소스 레이아웃·공통 유틸·프론트 JS 네임스페이스)으로 치환. 잔여 확인 `grep -rn '{{' .claude/skills/new-screen` 0건, 미치환 시 생성기가 `_guard_reextract()`로 기동 차단. 감사 명명표준이 eGov standard-db-naming과 다르면 `AUDIT_COLS`+감사 리터럴도 조정.

## 4

4. **standard-db-naming 스킬(선택).** DB 표준명명이 필요하면 킷 원본 `~/.claude/skills/standard-db-naming/`(스크립트만 포함 — 원본 xlsx 사전은 `assets/` 에 직접 두고, sqlite 는 빌드 산출물)을 그대로 쓸지, 레포 전용 사전으로 바꿀지 사용자에게 확인. 그대로 쓰면 복사하지 않는다(같은 이름 사본은 전역판에 가려 로드되지 않는다). 바꿀 거면 대상 레포 `.claude/skills/<repo>-db-naming/` 으로 복사하고 frontmatter `name` 도 같은 이름으로 바꾼다 — 디렉터리명까지 달라야 목록에 따로 뜬다. 복사 후 최초 사용 시 `python3 scripts/build_dictionary_db.py assets standard_dictionary.sqlite`로 로컬 sqlite를 1회 생성(순수 stdlib, pip 불필요).

## 6

6. **Obsidian 메모리 시각화 설정(선택).** memory 디렉터리를 Obsidian 볼트로 열어 메모리 그래프를 볼 수 있게, `agent-scaffold/obsidian/`의 설정(`community-plugins.json`·`plugins/obsidian-front-matter-title-plugin/data.json`)을 대상 프로젝트 memory 디렉터리(`~/.claude/projects/{{ENCODED_CWD}}/memory/`)의 `.obsidian/`로 복사한다(이미 `.obsidian`이 있으면 덮어쓰지 말고 `data.json`의 `templates.common.main`만 `metadata.title`로 맞춘다). 사용자에게 "Obsidian에서 그 memory 디렉터리를 볼트로 열고 → 커뮤니티 플러그인 **Front Matter Title** 설치 → 리로드하면 그래프 노드가 표시명(`metadata.title`)으로 뜬다"고 안내. 신규 프로젝트 memory는 비어 있어 노드가 없다가 세션 진행하며 채워진다(메모리 작성 규약이 frontmatter `title` 포함을 강제 → `metadata.title` 정규화). 상세=`docs/obsidian-memory-viz.md`.
