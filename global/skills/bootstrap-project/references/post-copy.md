# bootstrap-project — 복사 후 후처리

본문 `SKILL.md` 「설치 절차」 1단계에서 `.claude/` 를 복사한 직후 연다.

   - **복사 후 후처리(치환·설정 대상 — 플레이스홀더 치환 모집단 = `grep -rln '{{' .claude/`, 값만 고치는 설정 줄은 아래 항목에 함께 적는다):**
     - `secret-commit-guard.sh`: 상단 `EXCLUDE_PATH_REGEX` 의 **기본값은 빈 값(=전 파일 스캔)**이다. 팀이 tracked 로 관리하는 접속정보 파일(정본 DB 덤프 디렉터리·추적 프로파일 등)만 예외로 추가한다 — 넓게 넣을수록 실제 자격증명이 무검문 통과한다.
     - `prod-db-guard.sh`: 상단 `ALLOWED_DB_HOSTS_REGEX`에 이 프로젝트 dev DB 호스트 추가(미추가 시 localhost 외 전부 차단 — 과차단이지 구멍은 아님).
     - `module-isolation-reminder.sh`: **`{{MODULE_CORE}}`·`{{MODULE_ADMIN}}`·`{{MODULE_FRONT}}` 플레이스홀더를 이 레포 실제 모듈명으로 치환**(미치환 시 web 모듈 경로 매칭 실패 → 격리 리마인더가 조용히 무기능. step 1 말미 `grep -r '{{' .claude/`에서 잔여 검출).
     - **모듈·경로·포트 일괄 치환(훅 `.claude/hooks/`·스크립트 `.claude/scripts/`·jsharness `.claude/jsharness/lib/`·`README.md`):** `stale-app-verify-guard.sh`·`compact-state-reinject.sh`·`mvn-test-record.sh`·`mvn-test-result-gate.sh`·`profile-key-diff-guard.sh`·`text-constant-3layer-reminder.sh`·`ponytail-debt.sh`·`token_usage.py`·`jsharness/lib/*`·`hooks/git/git-hooks.test.sh` 와 각 `*.test.sh` 가 `{{MODULE_*}}`·`{{MAVEN_REPO}}`·`{{ADMIN_PORT}}`/`{{FRONT_PORT}}`·`{{PORT_ENV_PREFIX}}`·`{{RUN_SKILL}}`/`{{REGRESS_SKILL}}`·`{{PROJECT_NAME}}`·`{{ENCODED_CWD}}`·`{{ROOT}}`·`{{PKG_PATH}}`·`{{JS_NS}}` 를 쓴다. **치환 후 `grep -rn '{{' .claude/` 0건**을 확인한다(미치환 훅은 매칭 실패로 조용히 무기능이 된다).
     - `roundtrip-verify-reminder.sh`: 대상 정규식 2개와 안내 문구를 **이 레포에서 실제로 다층 사고가 난 파일군**으로 채우거나, 이력이 없으면 `settings.json` 에서 이 훅 등록을 빼둔다(넓은 패턴은 오탐→우회 습관으로 훅을 죽인다).
     - `mvn-test-result-gate.sh`·`profile-key-diff-guard.sh`·`stale-app-verify-guard.sh`·`text-constant-3layer-reminder.sh`: 치환 후 짝 `*.test.sh` 를 1회 돌려 **양성·음성이 같이 도는지** 확인한다(통과만 확인하지 말 것).
     - `application*.properties` 프로파일 분리를 쓰지 않는 레포면 `profile-key-diff-guard.sh` 등록을 빼고 CLAUDE.md 의 프로파일 조항도 함께 삭제한다.
