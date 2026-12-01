(() => {
function installPrimeObserver(test = null) {
  const pageOrigin = test?.pageOrigin ?? "https://www.amazon.de";
  const serviceOrigin = test?.serviceOrigin ?? "https://atv-ps-eu.amazon.de";
  const detailPath = test?.detailPath ?? "/gp/video/detail/B0C9W51YD9";
  const resourcePath = "/playback/prs/GetVodPlaybackResources";
  const licensePath = "/playback/drm-vod/GetFairPlayLicense";
  if (location.origin !== pageOrigin || location.pathname.replace(/\/$/, "") !== detailPath) return false;
  const originalFetch = window.fetch;
  const originalOpen = XMLHttpRequest.prototype.open;
  const originalSend = XMLHttpRequest.prototype.send;
  const requests = new WeakMap();
  const candidates = new Map();
  const observedLicenses = new Map();
  const ambiguousGrants = new Set();
  let resourceReads = 0;
  let started = false;
  let active;
  let inFlight = false;
  let closed = false;

  function emit(type, payload = {}) {
    performance.mark("playbacklab-" + type);
    window.dispatchEvent(new CustomEvent("playbacklab-prime-event", {
      detail: JSON.stringify({ type, ...payload }),
    }));
  }

  function stop() {
    if (closed) return;
    closed = true;
    performance.mark("playbacklab-stopped");
    active = undefined;
    candidates.clear();
    observedLicenses.clear();
    ambiguousGrants.clear();
    for (const event of ["pointerdown", "click", "keydown"]) window.removeEventListener(event, onPlay, true);
    window.removeEventListener("playbacklab-prime-key", submitLicense);
    window.removeEventListener("playbacklab-prime-stop", stop);
    clearTimeout(deadline);
    if (window.fetch === observeFetch) window.fetch = originalFetch;
    if (XMLHttpRequest.prototype.open === observeOpen) XMLHttpRequest.prototype.open = originalOpen;
    if (XMLHttpRequest.prototype.send === observeSend) XMLHttpRequest.prototype.send = originalSend;
  }

  function onPlay(event) {
    if (started || (event.type === "keydown" && !["Enter", " "].includes(event.key)) ||
        (event.type === "pointerdown" && event.button !== 0)) return;
    const selector = "button, [role=button], a";
    const control = event.composedPath().find((element) => element?.matches?.(selector)) ??
      event.target?.closest?.(selector);
    if (!control) return;
    const labels = [control.getAttribute("aria-label"), control.getAttribute("title"), control.innerText, control.textContent]
      .filter(Boolean).map((text) => text.trim().replace(/^Play(?=Fortsetzen|Abspielen|Jetzt ansehen)/i, ""));
    if (labels.some((label) => /trailer|vorschau|preview/i.test(label)) ||
        !labels.some((label) => /^(?:Abspielen|Fortsetzen|Jetzt ansehen|Resume|Continue watching|Play)(?:$|\s|:)/i.test(label))) return;
    if (!event.isTrusted && !test) return emit("main_click_untrusted");
    started = true;
    emit("main_clicked");
  }

  function classify(input, method) {
    if (closed || active || method?.toUpperCase() !== "POST" || !input) return null;
    try {
      const url = new URL(input, location.href);
      if (url.origin !== serviceOrigin || url.username || url.password || url.hash) return null;
      if (![resourcePath, licensePath].includes(url.pathname)) return null;
      const titleID = url.searchParams.get("titleId");
      if (!titleID || !/^(?:amzn1\.dv\.(?:gti|vcid)\.[0-9a-f-]{36}|[A-Z0-9]{10})$/i.test(titleID)) {
        emit("title_unconfirmed");
        return null;
      }
      return { titleID, url, resource: url.pathname === resourcePath };
    } catch { return null; }
  }

  function parse(text) {
    if (typeof text !== "string" || text.length > 300_000) return null;
    try { return JSON.parse(text); } catch { return null; }
  }

  async function readBody(value) {
    if (typeof value === "string") return parse(value);
    if (value instanceof Blob && value.size <= 300_000) return parse(await value.text());
    if (value instanceof ArrayBuffer || ArrayBuffer.isView(value)) {
      if (value.byteLength <= 300_000) return parse(new TextDecoder().decode(value));
    }
    return null;
  }

  function describe(payload) {
    const urls = payload?.vodPlaybackUrls?.result?.playbackUrls;
    const duration = urls?.fullTitleDurationMs;
    if (!Number.isFinite(duration)) return ["material_unconfirmed"];
    // Safari reported 6374 seconds for the playing main film on this detail page.
    if (duration < 6_284_000) return ["duration_below_window"];
    if (duration > 6_464_000) return ["duration_above_window"];
    const sets = urls?.urlSets;
    if (!Array.isArray(sets)) return ["manifest_unconfirmed"];
    const defaultID = urls.defaultUrlSetId;
    const preferred = defaultID ? sets.filter((item) => item?.urlSetId === defaultID) : sets;
    if (preferred.length !== 1) return ["manifest_unconfirmed"];
    const selected = preferred[0];
    let url;
    try { url = new URL(selected?.url); } catch { return ["manifest_unconfirmed"]; }
    if (url.protocol !== "https:" || url.port || url.username || url.password || url.hash ||
        !/\.(?:pv-cdn\.net|akamaized\.net|akamaihd\.net|fastly-edge\.com)$/.test(url.hostname) ||
        !/\.m3u8$/i.test(url.pathname) || url.href.length > 8192) return ["manifest_unconfirmed"];
    const certificate = payload?.fairPlayApplicationCertificate?.result?.encodedApplicationCertificate;
    if (typeof certificate !== "string" || !certificate || certificate.length > 20_000) {
      return ["certificate_unconfirmed"];
    }
    const keys = selected?.fairplayKeyIds;
    if (!Array.isArray(keys) || !keys.length || keys.length > 12 ||
        !keys.every((key) => typeof key === "string" && /^skd:\/\/.{1,1000}$/i.test(key))) {
      return ["keys_unconfirmed"];
    }
    return [null, { manifest: url.href, certificate, keys, duration }];
  }

  function associate(titleID, grant) {
    if (active || closed || ambiguousGrants.has(grant)) return;
    const context = candidates.get(grant);
    const license = observedLicenses.get(grant);
    if (!context || !license || context.titleID !== titleID || license.titleID !== titleID ||
        context.envelope !== license.envelope) return;
    active = { ...context, grant, licenseURL: license.url, attempt: crypto.randomUUID() };
    candidates.clear();
    observedLicenses.clear();
    emit("feature", { attempt: active.attempt, ...active.descriptor });
  }

  function handle(meta, body, status, response) {
    if (closed || active || !meta || status !== 200) return;
    emit(meta.resource ? "resource_http_200" : "original_license_http_200");
    if (!body) return emit("request_body_unavailable");
    if (meta.resource) {
      const declaredTitle = body?.vodPlaybackUrlsRequest?.playbackSettingsRequest?.titleId;
      if (declaredTitle && declaredTitle !== meta.titleID) return emit("title_unconfirmed");
      const material = body?.globalParameters?.videoMaterialType ?? body?.materialType;
      if (typeof material === "string" && /trailer|preview|bonus/i.test(material)) {
        return emit("explicit_preview");
      }
      const [issue, descriptor] = describe(response);
      if (issue) return emit(issue);
      const grant = response?.sessionization?.sessionHandoffToken;
      const envelope = body?.globalParameters?.playbackEnvelope;
      if (typeof grant !== "string" || !grant || typeof envelope !== "string" || !envelope) {
        return emit("session_unconfirmed");
      }
      if (candidates.size >= 6) return emit("ambiguous_context");
      const previous = candidates.get(grant);
      if (previous && (previous.titleID !== meta.titleID || previous.envelope !== envelope ||
          JSON.stringify(previous.descriptor) !== JSON.stringify(descriptor))) {
        ambiguousGrants.add(grant);
        return emit("ambiguous_context");
      }
      candidates.set(grant, { titleID: meta.titleID, envelope, descriptor });
      associate(meta.titleID, grant);
    } else {
      const { sessionHandoffToken: grant, playbackEnvelope: envelope } = body;
      if (typeof grant !== "string" || !grant || typeof envelope !== "string" || !envelope) {
        return emit("session_unconfirmed");
      }
      if (observedLicenses.size >= 6) return emit("ambiguous_context");
      const previous = observedLicenses.get(grant);
      if (previous && (previous.titleID !== meta.titleID || previous.envelope !== envelope ||
          previous.url !== meta.url.href)) {
        ambiguousGrants.add(grant);
        return emit("ambiguous_context");
      }
      observedLicenses.set(grant, { titleID: meta.titleID, envelope, url: meta.url.href });
      associate(meta.titleID, grant);
    }
  }

  function observeFetch(input, init) {
    const raw = typeof input === "string" ? input : input instanceof URL ? input.href : input?.url;
    const meta = started && classify(raw, init?.method ?? input?.method);
    if (!meta || resourceReads++ >= 12) return originalFetch.apply(this, arguments);
    let read = Promise.resolve(null);
    if (init?.body) read = readBody(init.body).catch(() => null);
    else if (!init?.body && input instanceof Request) {
      try { read = input.clone().text().then(parse).catch(() => null); } catch {}
    }
    const result = originalFetch.apply(this, arguments);
    result.then(async (response) => {
      const body = await read;
      const values = meta.resource && body && response.ok ? parse(await response.clone().text()) : null;
      handle(meta, body, response.status, values);
    }).catch(() => emit("observation_unavailable"));
    return result;
  }

  function observeOpen(method, url) {
    const meta = classify(String(url), String(method));
    if (meta) requests.set(this, meta);
    else requests.delete(this);
    return originalOpen.apply(this, arguments);
  }

  function observeSend(data) {
    const meta = requests.get(this);
    if (started && meta && resourceReads++ < 12) {
      const read = readBody(data).catch(() => null);
      this.addEventListener("loadend", async () => {
        try {
          const response = !meta.resource ? null :
            this.responseType === "json" ? this.response : parse(this.responseText);
          handle(meta, await read, this.status, response);
        } catch { emit("observation_unavailable"); }
      }, { once: true });
    }
    return originalSend.apply(this, arguments);
  }

  async function submitLicense(event) {
    const request = parse(event.detail);
    if (!active || closed || inFlight || request?.attempt !== active.attempt ||
        typeof request.id !== "string" || typeof request.spc !== "string" ||
        !request.spc || request.spc.length > 32_000) return;
    inFlight = true;
    let status = 0;
    let ckc = null;
    try {
      const response = await originalFetch.call(window, active.licenseURL, {
        method: "POST",
        credentials: "include",
        redirect: "error",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          playbackEnvelope: active.envelope,
          sessionHandoffToken: active.grant,
          licenseChallenge: request.spc,
        }),
      });
      status = response.status;
      if (response.ok) {
        const answer = parse(await response.text())?.fairPlayLicense?.license;
        if (typeof answer === "string" && answer.length <= 32_000) ckc = answer;
      }
    } catch {}
    finally {
      inFlight = false;
      if (!closed) {
        performance.mark("playbacklab-license-http-" + status);
        performance.mark(ckc === null ? "playbacklab-license-field-missing" : "playbacklab-license-field-present");
        emit("license", { attempt: request.attempt, id: request.id, status, ckc });
      }
    }
  }

  for (const event of ["pointerdown", "click", "keydown"]) window.addEventListener(event, onPlay, true);
  window.addEventListener("playbacklab-prime-key", submitLicense);
  window.addEventListener("playbacklab-prime-stop", stop, { once: true });
  window.addEventListener("pagehide", stop, { once: true });
  const deadline = setTimeout(stop, 105_000);
  window.fetch = observeFetch;
  XMLHttpRequest.prototype.open = observeOpen;
  XMLHttpRequest.prototype.send = observeSend;
  emit("armed");
  return true;
}

if (typeof module !== "undefined" && module.exports) module.exports = { installPrimeObserver };
else installPrimeObserver();
})();
