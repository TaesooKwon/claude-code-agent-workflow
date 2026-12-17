#!/usr/bin/env bash
# commit-review.js 반증 시험 — 모델·추론강도 오버라이드의 하향 판정(머리 주석 "하향의 기준"·MODEL_POLICY 블록).
#   방식: 워크플로를 API 엔진과 같은 적재 방식(`export` 접두 제거 + "use strict" AsyncFunction)으로 컴파일하고
#         스텁(agent = null 또는 고정 지적·판정 · parallel = 예외를 세며 null + 경계 JSON 직렬화 · log = 수집)으로 끝까지 돌려
#         로그 줄·반환값 modelPolicy·agent 에 넘어간 옵션을 단언한다. 컴파일 실패 = 구문 오류로 센다
#         (`node --check` 는 export 가 있는 이 파일에서 깨진 사본도 통과시켜 구문 검사로 쓰지 않는다).
#   범위: 스크립트 안의 판정·로그·반환·옵션 조립까지. 런타임이 모델 이름을 받거나 바꾸는 동작은 스텁으로 재현하지 않는다.
#   사용: bash test-commit-review.sh          (대상 바꾸기 = CR=<commit-review.js 경로> — 구판 대조용)
#   판정: 마지막 줄 `Tests run: N, Passed: P, Failed: F` — N > 0 이고 F = 0 일 때만 exit 0.
set -u
KIT=$(cd "$(dirname "$0")" && pwd) || exit 2
CR=${CR:-$KIT/global/agent-scaffold/claude/workflows/commit-review.js}
[ -f "$CR" ] || { echo "대상 파일 없음: $CR — 실행하지 않았다"; exit 2; }
command -v node >/dev/null 2>&1 || { echo "node 없음 — 실행하지 않았다"; exit 2; }
node - "$CR" <<'JS'
'use strict'
const fs = require('fs')
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor
let pass = 0
let fail = 0
function ok(name, cond, detail) {
  if (cond) { pass++; console.log('PASS ' + name) } else { fail++; console.log('FAIL ' + name + (detail ? ' — ' + detail : '')) }
}
function finish() {
  console.log(`Tests run: ${pass + fail}, Passed: ${pass}, Failed: ${fail}`)
  process.exit(fail === 0 && pass > 0 ? 0 : 1)
}

let fn = null
try {
  const src = fs.readFileSync(process.argv[2], 'utf8').replace(/^export\s+(?=const\s+meta\b)/m, '')
  fn = new AsyncFunction('agent', 'parallel', 'log', 'args', '"use strict";\n' + src)
  ok('C0 컴파일(API 엔진 적재 방식)', true)
} catch (e) {
  ok('C0 컴파일(API 엔진 적재 방식)', false, e.message)
  finish()
}

// withFindings = finder 가 지적 1건을 내고 verify 가 판정을 돌려준다(verify 단계 옵션까지 보려고). 아니면 agent 는 언제나 null.
async function run(args, withFindings) {
  const logs = []
  const calls = []
  const thunkErrors = []
  const agent = async (prompt, opts) => {
    const o = opts || {}
    const isVerify = !!(o.schema && Array.isArray(o.schema.required) && o.schema.required.indexOf('verdicts') !== -1)
    calls.push({ stage: isVerify ? 'verify' : 'finder', hasModel: 'model' in o, model: o.model, hasEffort: 'effort' in o, effort: o.effort })
    if (!withFindings) return null
    if (isVerify) {
      const ids = (String(prompt).match(/"id":"G\d+"/g) || []).map((x) => x.slice(6, -1))
      return { verdicts: ids.map((id) => ({ id: id, isReal: false, reason: 'stub' })) }
    }
    return {
      stagedFiles: ['a.js'],
      reviewedFiles: ['a.js'],
      findings: [{ title: 'stub', file: 'a.js', changedLine: 'a.js:1 x', severity: 'low', failureScenario: 's', fix: 'f' }],
    }
  }
  const parallel = async (thunks) => {
    const out = []
    for (const t of thunks) {
      try {
        const v = await t()
        out.push(v === undefined ? null : JSON.parse(JSON.stringify(v)))
      } catch (e) {
        thunkErrors.push(e && e.message)
        out.push(null)
      }
    }
    return out
  }
  const log = (m) => { logs.push(String(m)) }
  let ret = null
  let err = null
  try { ret = await fn(agent, parallel, log, args) } catch (e) { err = e }
  return { logs, calls, thunkErrors, ret, err }
}

const warnLines = (r) => r.logs.filter((l) => l.indexOf('⚠️ 모델·추론강도') === 0)
const infoLines = (r) => r.logs.filter((l) => l.indexOf('ℹ️ 모델·추론강도 오버라이드') === 0)
const inheritLines = (r) => r.logs.filter((l) => l.indexOf('ℹ️ 모델을 넘기지 않은 단계') === 0)
const rawItems = (r) => (r.ret && r.ret.modelPolicy && Array.isArray(r.ret.modelPolicy.reportToUser)) ? r.ret.modelPolicy.reportToUser : null
// reportToUser 항목을 "단계.축:사유 분류" 로 접는다(문구 세부가 아니라 어느 칸이 왜 걸렸는지를 본다).
function items(r) {
  const raw = rawItems(r)
  if (!raw) return null
  return raw.map((s) => {
    const t = String(s)
    const m = /^(finder|verify)\.(model|effort)=/.exec(t)
    const kind = t.indexOf('하향') !== -1 ? '하향' : t.indexOf('판정 불가') !== -1 ? '판정 불가' : t
    return m ? `${m[1]}.${m[2]}:${kind}` : kind
  }).sort()
}
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b)
const show = (r) => JSON.stringify({ items: rawItems(r), warn: warnLines(r), info: infoLines(r), inherit: inheritLines(r), err: r.err && r.err.message, thunkErrors: r.thunkErrors })
const ranThrough = (r) => r.err === null && !!r.ret && r.thunkErrors.length === 0

// 기준 이상 = 정보 줄만 · reportToUser 빈 배열
async function expectClean(name, args, withFindings) {
  const r = await run(args, withFindings)
  ok(`${name} 스크립트가 끝까지 돈다`, ranThrough(r), show(r))
  ok(`${name} 경고 줄 없음`, warnLines(r).length === 0, show(r))
  ok(`${name} 정보 줄(기준 이상) 1개`, infoLines(r).length === 1, show(r))
  ok(`${name} reportToUser = []`, same(items(r), []), show(r))
  return r
}
// 하향·판정 불가 = 경고 줄 1개(보고 지시 포함) · reportToUser = 기대 칸
async function expectWarn(name, args, want) {
  const r = await run(args)
  ok(`${name} 스크립트가 끝까지 돈다`, ranThrough(r), show(r))
  const w = warnLines(r)
  ok(`${name} 경고 줄 1개 + 보고 지시`, w.length === 1 && w[0].indexOf('사용자에게 보고하라') !== -1, show(r))
  ok(`${name} 정보 줄(기준 이상) 없음`, infoLines(r).length === 0, show(r))
  ok(`${name} reportToUser = ${want.join(',')}`, same(items(r), want.slice().sort()), show(r))
  return r
}

;(async () => {
  // ── 모델 = 스크립트 기준(호출 기본값 opus)과 견준다 ──
  const c1 = await expectClean('C1 model opus(실행자 배정 표 값)', { model: 'opus' })
  ok('C1 생략 줄 없음', inheritLines(c1).length === 0, show(c1))
  ok('C1 agent 에 model opus 그대로 · effort 키 없음', c1.calls.length > 0 && c1.calls.every((c) => c.model === 'opus' && !c.hasEffort), JSON.stringify(c1.calls[0]))
  ok('C1 modelPolicy.baselineModel = opus', !!c1.ret && !!c1.ret.modelPolicy && c1.ret.modelPolicy.baselineModel === 'opus', show(c1))
  await expectClean('C2 model fable(기준 위)', { model: 'fable' })
  await expectWarn('C3 model sonnet(하향)', { model: 'sonnet' }, ['finder.model:하향', 'verify.model:하향'])
  await expectWarn('C4 전체 ID(목록 밖)', { model: 'claude-opus-5-5' }, ['finder.model:판정 불가', 'verify.model:판정 불가'])
  await expectWarn('C5 대소문자 변형(목록 밖)', { model: 'Opus' }, ['finder.model:판정 불가', 'verify.model:판정 불가'])
  const c6 = await expectWarn('C6 문자열 아닌 값(목록 밖)', { model: ['opus'] }, ['finder.model:판정 불가', 'verify.model:판정 불가'])
  ok('C6 항목이 배열 표기로 남는다(문자열 opus 와 구분)', (rawItems(c6) || []).some((s) => String(s).indexOf('["opus"]') !== -1), show(c6))
  await expectWarn('C12 단계별 — verify 만 하향', { finderModel: 'opus', verifyModel: 'haiku' }, ['verify.model:하향'])
  const c14 = await expectClean('C14 args 가 JSON 문자열', '{"model":"opus"}')
  ok('C14 문자열 복구 경고는 그대로', c14.logs.some((l) => l.indexOf('JSON 문자열로 전달됐다') !== -1), show(c14))

  // ── 추론 강도 = 기준을 받지 않는다 · 서열 꼭대기(max)만 기준 이상 ──
  const c7 = await expectWarn('C7 effort high', { effort: 'high' }, ['finder.effort:판정 불가', 'verify.effort:판정 불가'])
  ok('C7 모델 생략 줄(finder·verify)', inheritLines(c7).length === 1 && inheritLines(c7)[0].indexOf('finder·verify') !== -1, show(c7))
  await expectClean('C8 effort max(서열 꼭대기)', { model: 'opus', effort: 'max' })
  await expectWarn('C9 effort xhigh', { model: 'opus', effort: 'xhigh' }, ['finder.effort:판정 불가', 'verify.effort:판정 불가'])
  await expectWarn('C10 effort low', { model: 'opus', effort: 'low' }, ['finder.effort:판정 불가', 'verify.effort:판정 불가'])
  await expectWarn('C11 effort 대소문자 변형 MAX', { model: 'opus', effort: 'MAX' }, ['finder.effort:판정 불가', 'verify.effort:판정 불가'])
  await expectWarn('C19 호출자가 기준을 신고해도 경고는 꺼지지 않는다', { model: 'opus', effort: 'medium', baselineEffort: 'medium' }, ['finder.effort:판정 불가', 'verify.effort:판정 불가'])

  // ── 오버라이드 없음 · 일부 생략 ──
  const c13 = await run({})
  ok('C13 무지정 — 스크립트가 끝까지 돈다', ranThrough(c13), show(c13))
  ok('C13 무지정 — 경고·기준 이상 줄 없음', warnLines(c13).length === 0 && infoLines(c13).length === 0, show(c13))
  ok('C13 무지정 — 생략 줄에 finder·verify', inheritLines(c13).length === 1 && inheritLines(c13)[0].indexOf('finder·verify') !== -1, show(c13))
  ok('C13 무지정 — reportToUser = []', same(items(c13), []), show(c13))
  ok('C13 무지정 — agent 에 model·effort 키 없음(상속)', c13.calls.length > 0 && c13.calls.every((c) => !c.hasModel && !c.hasEffort), JSON.stringify(c13.calls[0]))
  const c17 = await expectClean('C17 finderModel 만 opus', { finderModel: 'opus' })
  ok('C17 생략 줄 = verify 만', inheritLines(c17).length === 1 && /\(verify\)/.test(inheritLines(c17)[0]), show(c17))

  // ── 값 전달 회귀(finder·verify 단계) · 판정 예외 ──
  const c18 = await run({ model: 'sonnet', effort: 'low' })
  ok('C18 finder agent 에 model·effort 그대로', c18.calls.length > 0 && c18.calls.every((c) => c.model === 'sonnet' && c.effort === 'low'), JSON.stringify(c18.calls[0]))
  const c20 = await run({ finderModel: 'opus', verifyModel: 'fable', effort: 'max' }, true)
  const v20 = c20.calls.filter((c) => c.stage === 'verify')
  const f20 = c20.calls.filter((c) => c.stage === 'finder')
  ok('C20 verify 경로 — 스크립트가 끝까지 돈다', ranThrough(c20), show(c20))
  ok('C20 verify agent 호출 있음 + model fable·effort max 그대로', v20.length > 0 && v20.every((c) => c.model === 'fable' && c.effort === 'max'), JSON.stringify(c20.calls))
  ok('C20 finder agent 에 model opus·effort max 그대로', f20.length > 0 && f20.every((c) => c.model === 'opus' && c.effort === 'max'), JSON.stringify(f20[0]))
  ok('C20 reportToUser = []', same(items(c20), []), show(c20))
  const boom = { toString() { throw new Error('toString 폭발') } }
  const c16 = await run({ model: boom })
  ok('C16 판정 예외 — 스크립트가 끝까지 돈다', ranThrough(c16), show(c16))
  ok('C16 판정 예외 — 경고 줄 + 보고 지시', warnLines(c16).some((l) => l.indexOf('예외') !== -1 && l.indexOf('사용자에게 보고하라') !== -1), show(c16))
  ok('C16 판정 예외 — reportToUser 에 예외 표식', (rawItems(c16) || []).some((s) => String(s).indexOf('예외') !== -1), show(c16))
  finish()
})().catch((e) => { ok('하니스 예외', false, e && e.stack); finish() })
JS
