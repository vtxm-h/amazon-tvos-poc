import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'
import { createContext, SourceTextModule, SyntheticModule } from 'node:vm'

const revision = '051029341e0fa61fc6cc85f8d452a5f342efc747'
const reference = fileURLToPath(new URL('../../openflix/', import.meta.url))
const readSource = (path) => execFileSync('git', ['-C', reference, 'show', `${revision}:${path}`], { encoding: 'utf8' })
const parserSource = readSource('src/primePlayback.mjs')
const fairPlaySource = readSource('src/fairPlay.mjs')
const orchestratorSource = readSource('web/primeNative.mjs')

// This origin satisfies the historical parser's literal allowlist. It is only parsed.
const service = 'https://atv-ps.primevideo.com'
const urlSet = (id, url = `https://media.example.invalid/${id}.m3u8`, keys = [`skd://${id}`]) =>
  ({ urlSetId: id, url, fairplayKeyIds: keys })

function response(origin, sets = [urlSet(origin)], defaultID = sets[0].urlSetId) {
  return {
    titleId: `response-title-${origin}`,
    provenance: `response-origin-${origin}`,
    sessionization: { sessionHandoffToken: `fixture-handoff-${origin}` },
    fairPlayApplicationCertificate: { result: { encodedApplicationCertificate: `fixture-cert-${origin}` } },
    vodPlaybackUrls: { result: { playbackUrls: { urlSets: sets, defaultUrlSetId: defaultID } } },
  }
}

function resource(title, origin, at, material = 'Feature') {
  return {
    at,
    url: `${service}/playback/prs/GetVodPlaybackResources?titleId=${title}`,
    body: JSON.stringify({
      material,
      observedSession: `fixture-session-${title}`,
      globalParameters: { playbackEnvelope: `fixture-envelope-${title}` },
    }),
    response: response(origin),
  }
}

function license(title, at) {
  return {
    at,
    url: `${service}/playback/drm-vod/GetFairPlayLicense?titleId=${title}`,
    observedSession: `fixture-session-${title}`,
    material: 'Feature',
  }
}

const parser = await import(`data:text/javascript;base64,${Buffer.from(parserSource).toString('base64')}`)

test('historical pairing can mix different titles, sessions and material types', () => {
  const a = resource('title-a', 'first', 100)
  const b = resource('title-b', 'other-title', 101, 'Trailer')
  const keyA = { ...license('title-a', 102), status: 403 }
  const pair = parser.latestPlaybackPair([a, b, keyA])
  assert.equal(pair.prs, b, 'characterization: the latest prior resource for the wrong title wins')
  assert.equal(pair.license, keyA, 'characterization: an HTTP error still qualifies as a license observation')
  const descriptor = parser.primePlaybackFromCaptures([a, b, keyA])
  assert.equal(descriptor.titleId, 'title-a')
  assert.equal(descriptor.hlsUrl, urlSet('other-title').url)
  assert.equal(descriptor.envelope, 'fixture-envelope-title-b')
  assert.equal(JSON.parse(descriptor.prsBody).observedSession, 'fixture-session-title-b')
  assert.equal(JSON.parse(descriptor.prsBody).material, 'Trailer')
  assert.equal(descriptor.observedSession, undefined, 'the descriptor has no verified pairing field')
  assert.equal(descriptor.material, undefined)
})

async function runHandoff(exchange) {
  const first = resource('title-a', 'initial', 100)
  const officialLicense = license('title-a', 102)
  const calls = []
  const traces = []
  let request
  let handler
  let selected
  const sandbox = createContext({
    URL,
    navigator: { userAgent: 'Fixture Macintosh', requestMediaKeySystemAccess() {} },
  })
  const bridge = {
    tauriListen: () => async (name, callback) => {
      assert.equal(name, 'prime-oracle')
      handler = callback
    },
    tauriInvoke: () => async (command, input) => {
      calls.push(command)
      request = input
      return exchange()
    },
  }
  const boundaries = new Map([
    ['./bridge.mjs', bridge],
    ['./primePane.mjs', {
      playPrimeInPane: async () => {
        calls.push('open')
        handler({ payload: first })
        handler({ payload: officialLicense })
        return true
      },
      closePrimePane: async () => { calls.push('close') },
    }],
    ['./primeTrace.mjs', { primeTrace: (event) => { traces.push(event) } }],
    ['./screenFlow.mjs', {
      transitionTo: async (state) => {
        assert.equal(state.screen, 'player')
        calls.push('transition')
        selected = state.selectedItem.prime
      },
    }],
    ['./state.mjs', { state: { shell: {}, redraw() {} } }],
  ])
  const modules = new Map([
    ['../src/primePlayback.mjs', new SourceTextModule(parserSource, { context: sandbox })],
    ['../src/fairPlay.mjs', new SourceTextModule(fairPlaySource, { context: sandbox })],
    ...Array.from(boundaries, ([path, exports]) => [path, new SyntheticModule(Object.keys(exports), function () {
      for (const [name, value] of Object.entries(exports)) this.setExport(name, value)
    }, { context: sandbox })]),
  ])
  const orchestrator = new SourceTextModule(orchestratorSource, { context: sandbox })
  await orchestrator.link((path) => {
    assert.ok(modules.has(path), 'only isolated source modules and mocked boundaries may be loaded')
    return modules.get(path)
  })
  await orchestrator.evaluate()
  assert.equal(await orchestrator.namespace.tryPrimeNative('https://detail.example.invalid/title-a', {
    title: 'Fixture film', titleId: 'title-a',
  }), true)
  assert.deepEqual(calls, ['open', 'prime_session_mint', 'close', 'transition'])
  assert.equal(request.url, first.url)
  assert.equal(request.body, first.body)
  assert.equal(selected.prsBody, first.body)
  assert.equal(selected.envelope, 'fixture-envelope-title-a')
  assert.equal(selected.licenseUrl, officialLicense.url)
  assert.equal(selected.titleId, 'title-a')
  assert.equal(selected.provenance, undefined, 'no explicit selected response origin is carried forward')
  return { selected, traces }
}

for (const [name, exchange, expected, expectedMintTrace] of [
  ['second acquisition supplies its own resource fields', () => response('second'), 'second', ['session-minted']],
  ['failed acquisition falls back to the initial response', () => { throw new Error('fixture failure') }, 'initial', ['session-fallback']],
  ['unparseable second response falls back despite the mint marker', () => 'not JSON', 'initial', ['session-minted', 'session-fallback']],
  ['parsable but incomplete second response falls back', () => ({ sessionization: {} }), 'initial', ['session-minted', 'session-fallback']],
]) {
  test(name, async () => {
    const { selected, traces } = await runHandoff(exchange)
    assert.equal(selected.hlsUrl, urlSet(expected).url)
    assert.equal(selected.keyId, `skd://${expected}`)
    assert.equal(selected.certBase64, `fixture-cert-${expected}`)
    assert.equal(selected.handoffToken, `fixture-handoff-${expected}`)
    assert.deepEqual(traces.filter((trace) => trace.startsWith('session-')), expectedMintTrace)
  })
}

test('second response title claim can disagree without rechecking the observed title', async () => {
  const second = { ...response('second'), titleId: 'title-b' }
  const { selected } = await runHandoff(() => second)
  assert.equal(selected.titleId, 'title-a')
  assert.equal(selected.handoffToken, 'fixture-handoff-second')
  assert.notEqual(selected.titleId, second.titleId)
})

test('historical descriptor A–H: URL defaults, path, keys, certificate and title', () => {
  const first = urlSet('first')
  const second = urlSet('second')
  const suffixless = urlSet('suffixless', 'https://media.example.invalid/stream')
  const unknownKey = { ...first, fairplayKeyIds: undefined }
  const conflictingKey = { ...first, fairplayKeyIds: ['skd://other-content'] }
  const cases = [
    [response('initial'), urlSet('initial').url, 'skd://initial'],
    [response('initial', [first, second], 'second'), second.url, 'skd://second'],
    [response('initial', [first, second], null), first.url, 'skd://first'],
    [response('initial', [suffixless]), suffixless.url, 'skd://suffixless'],
    [response('initial', [unknownKey]), first.url, ''],
    [response('initial', [conflictingKey]), first.url, 'skd://other-content'],
  ]
  for (const [body, expectedURL, expectedKey] of cases) {
    const descriptor = parser.primePlaybackFromCapture({ ...resource('title-a', 'initial', 100), response: body }, license('title-a', 102))
    assert.equal(descriptor.hlsUrl, expectedURL)
    assert.equal(descriptor.keyId, expectedKey)
  }
  const invalidCert = response('initial')
  invalidCert.fairPlayApplicationCertificate.result.encodedApplicationCertificate = 'not-der'
  const descriptor = parser.primePlaybackFromCapture({ ...resource('title-b', 'second', 100), response: invalidCert }, license('title-a', 102))
  assert.equal(descriptor.certBase64, 'not-der', 'only the historical descriptor parser is under test')
  assert.equal(descriptor.titleId, 'title-a', 'the resource title is not cross-checked')
})
