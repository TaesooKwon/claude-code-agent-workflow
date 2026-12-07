# bootstrap-project — 레포별 분기

본문 `SKILL.md` 의 포인터가 가리킬 때 연다.

## DB MCP 없는 레포

**DB MCP가 아예 없는 레포 분기:** `.mcp.json`에 DB MCP가 없으면(사용자도 없다고 확인) `{{DB_MCP}}` 치환 대신 ①`settings.json`의 `mcp__{{DB_MCP}}__mysql_query` 줄을 삭제하고 ②CLAUDE.md/harness.md의 DB MCP 관련 조항을 트리밍 대상으로 처리한다. DB MCP가 있는 경우에도 도구명(`mysql_query`)이 다를 수 있으니 `.mcp.json` 실측으로 확인 후 치환한다.

## gates.local

     - **레포별 게이트 추가·제외 = 디스패처를 고치지 말고 `.claude/hooks/git/gates.local`**(메인 트리 기준 · 커밋 모드만): 한 줄에 `+<게이트>`·`-<게이트>`, `#` 주석. `+` 는 머리 주석에 게이트 표지(`# 커밋 내용 게이트(층 A`)가 있는 `.claude/hooks/<이름>.sh` 만, `secret-commit-guard`·`sql-staging-guard` 는 뺄 수 없다. 형식·판독 오류는 커밋을 막는다(fail-closed). 적용 요약은 커밋 stderr 와 SessionStart(`git-hooks-check.sh`)에 나온다. 형식 정본 = `.claude/hooks/lib/gates-local.sh` 머리말.
