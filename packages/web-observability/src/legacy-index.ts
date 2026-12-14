/**
 * 구형 브라우저(예: Chrome 38 TV)용 진입점(/legacy). 통합 진입점(.)의 브라우저 구현은 HyperDX·web-vitals 와 최신 내장 API 를 써서 돌지 않는다.
 * 다른 진입점처럼 ES2020 으로 빌드하고 ES5 변환은 쓰는 앱의 번들러가 맡는다. 내장 API 는 ES5 것만 쓴다(`tsconfig.legacy.json` 으로 타입 검사).
 * 보내는 이벤트는 통합 진입점의 Web Vitals 와 같은 형식이고 `rum.sdk` 만 `legacy` 다.
 */

/** `startLegacyWebVitals` 옵션 */
export type LegacyWebVitalsOptions = {
  /** 같은 출처 OTLP 수신 경로(예: `/otel`). 로그는 `${endpoint}/v1/logs` 로 보낸다 */
  endpoint: string;
  /** deployment.environment.name */
  environment?: string;
  /** service.version */
  release?: string;
  /** 지표를 모아 보내기까지 기다리는 시간(ms). 그 전에 페이지를 떠나면 그때 보낸다. 기본 20000 */
  sendDelay?: number;
  /** service.name — 브라우저 수집기가 받도록 `-browser` 로 끝나야 한다 */
  service: string;
  /** 페이지 로드 단위 비율(0~1). 기본 1 */
  webVitalsSampleRate?: number;
};

type LegacyAttributeValue = number | string;

type LegacyMetrics = { [name: string]: number };

const DEFAULT_SEND_DELAY = 20000;
const TRACEPARENT = /^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$/;
const SESSION_COOKIE = /(?:^|;\s*)o11y_sid=([0-9a-f]{32})(?:;|$)/;

function attribute(key: string, value: LegacyAttributeValue) {
  return {
    key,
    value:
      typeof value === "number"
        ? { doubleValue: value }
        : { stringValue: value },
  };
}

function readPageTrace() {
  const meta = document.querySelector('meta[name="traceparent"]');
  const match = TRACEPARENT.exec((meta && meta.getAttribute("content")) || "");
  // 미샘플 요청은 서버 트레이스가 없으므로 잇지 않는다
  if (!match || (parseInt(match[3] as string, 16) & 1) !== 1) {
    return undefined;
  }
  return { spanId: match[2] as string, traceId: match[1] as string };
}

function readSessionId() {
  const match = SESSION_COOKIE.exec(document.cookie);
  return match ? match[1] : undefined;
}

function pageStartTime() {
  const { performance } = window;
  const timing = performance && performance.timing;
  return Math.round(
    (performance && performance.timeOrigin) ||
      (timing && timing.navigationStart) ||
      Date.now()
  );
}

/**
 * 경량 Web Vitals 리포터(LCP·CLS·FCP·TTFB·PAGE_LOAD). 페이지마다 한 번, 로드 뒤 `sendDelay` 가 지나거나 페이지를 떠날 때 보낸다.
 * `PerformanceObserver` 가 없으면 Navigation Timing(TTFB·PAGE_LOAD)만 보낸다. 전송은 비동기 XHR(구형 TV 에 sendBeacon·fetch 가 없다).
 */
export function startLegacyWebVitals(options: LegacyWebVitalsOptions) {
  const sampleRate =
    options.webVitalsSampleRate === undefined ? 1 : options.webVitalsSampleRate;
  if (!options.endpoint || Math.random() >= sampleRate) {
    return;
  }
  const metrics: LegacyMetrics = {};
  const observers: PerformanceObserver[] = [];
  const path = window.location.pathname;
  const pageStart = pageStartTime();
  // 한 번만 보내므로 delta 는 값과 같고, id 는 페이지·지표마다 고유하게
  const pageId = `${pageStart}-${Math.random().toString(36).slice(2, 10)}`;
  const pageTrace = readPageTrace();
  const sessionId = readSessionId();
  let sent = false;

  function observe(type: string, handler: (entry: PerformanceEntry) => void) {
    try {
      const observer = new PerformanceObserver((list) => {
        const entries = list.getEntries();
        for (let i = 0; i < entries.length; i += 1) {
          handler(entries[i] as PerformanceEntry);
        }
      });
      observer.observe({ buffered: true, type });
      observers.push(observer);
    } catch {
      // PerformanceObserver 나 이 항목 타입이 없는 브라우저
    }
  }

  observe("largest-contentful-paint", (entry) => {
    metrics.LCP = entry.startTime;
  });
  observe("layout-shift", (entry) => {
    const shift = entry as PerformanceEntry & {
      hadRecentInput: boolean;
      value: number;
    };
    if (!shift.hadRecentInput) {
      metrics.CLS = (metrics.CLS || 0) + shift.value;
    }
  });

  function collectTiming() {
    const { performance } = window;
    const timing = performance && performance.timing;
    if (timing && timing.loadEventEnd > 0) {
      metrics.TTFB = timing.responseStart - timing.navigationStart;
      metrics.PAGE_LOAD = timing.loadEventEnd - timing.navigationStart;
    }
    const paints =
      performance && performance.getEntriesByType
        ? performance.getEntriesByType("paint")
        : [];
    for (let i = 0; i < paints.length; i += 1) {
      const paint = paints[i] as PerformanceEntry;
      if (paint.name === "first-contentful-paint") {
        metrics.FCP = paint.startTime;
      }
    }
  }

  function send() {
    if (sent) {
      return;
    }
    sent = true;
    for (let i = 0; i < observers.length; i += 1) {
      (observers[i] as PerformanceObserver).disconnect();
    }
    collectTiming();
    const names = Object.keys(metrics);
    if (names.length === 0) {
      return;
    }
    const reportedAt = Date.now();
    const records = [];
    for (let i = 0; i < names.length; i += 1) {
      const name = (names[i] as string).toLowerCase();
      const value = metrics[names[i] as string] as number;
      const attributes = [
        attribute("event.name", "browser.web_vital"),
        attribute("browser.web_vital.delta", value),
        attribute("browser.web_vital.id", `${name}-${pageId}`),
        attribute("browser.web_vital.name", name),
        attribute("browser.web_vital.value", value),
        attribute("rum.sdk", "legacy"),
        attribute("url.path", path),
        attribute("watcha.web_vital.reported_after_ms", reportedAt - pageStart),
      ];
      if (sessionId) {
        attributes.push(attribute("session.id", sessionId));
      }
      records.push({
        attributes,
        body: { stringValue: name },
        eventName: "browser.web_vital",
        observedTimeUnixNano: `${reportedAt}000000`,
        severityNumber: 9,
        severityText: "INFO",
        spanId: pageTrace && pageTrace.spanId,
        timeUnixNano: `${pageStart}000000`,
        traceId: pageTrace && pageTrace.traceId,
      });
    }
    const resource = [attribute("service.name", options.service)];
    if (options.release) {
      resource.push(attribute("service.version", options.release));
    }
    if (options.environment) {
      resource.push(
        attribute("deployment.environment.name", options.environment)
      );
    }
    const body = JSON.stringify({
      resourceLogs: [
        {
          resource: { attributes: resource },
          scopeLogs: [
            { logRecords: records, scope: { name: "watcha.rum.web-vitals" } },
          ],
        },
      ],
    });
    // 동기 XHR 은 화면을 멈추므로 페이지를 떠날 때도 비동기로 보낸다(유실은 감수)
    try {
      const xhr = new XMLHttpRequest();
      xhr.open("POST", `${options.endpoint}/v1/logs`);
      xhr.setRequestHeader("content-type", "application/json");
      xhr.send(body);
    } catch {
      // 전송 실패는 무시한다
    }
  }

  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "hidden") {
      send();
    }
  });
  window.addEventListener("pagehide", send);
  function scheduleSend() {
    setTimeout(
      send,
      options.sendDelay === undefined ? DEFAULT_SEND_DELAY : options.sendDelay
    );
  }
  if (document.readyState === "complete") {
    scheduleSend();
  } else {
    window.addEventListener("load", scheduleSend);
  }
}
