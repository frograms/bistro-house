/**
 * Sentry 와 함께 쓰는 기간의 연결 코드(임시, 서버 전용).
 * Sentry(Node)는 OTel 트레이서를 직접 등록하므로, `O11y.init` 에 넘긴 서버 설정으로 그 트레이서의 스팬을 OTLP 로도 보낸다.
 * Sentry 를 걷어내면 이 진입점은 지우고 `/tracing` 의 `startTracing` 으로 바꾼다.
 *
 * 순서: `O11y.init({ server })` → `Sentry.init({ ...sentryOptions(dsn) })` → `installW3CPropagator()`
 */
import { propagation } from "@opentelemetry/api";
import { CompositePropagator } from "@opentelemetry/core";
import { SentryPropagator } from "@sentry/opentelemetry";

import type { ServerOptions } from "../../type/observability-types.ts";
import { resourceAttributes } from "../../util/attribute-utils.ts";
import { getServerConfig } from "../server/server-config.ts";
import { createOtlpSpanProcessor } from "../server/server-otel.ts";
import { SampledTraceContextPropagator } from "../server/server-propagator.ts";
import { ResourceSpanProcessor } from "../server/server-resource.ts";

function requireConfig() {
  const config = getServerConfig();
  if (!config) {
    throw new Error(
      "[web-observability] O11y.init({ server }) 를 Sentry 연결보다 먼저 호출해야 합니다."
    );
  }
  return config;
}

function tracesEnabled(
  config: ServerOptions
): config is ServerOptions & { tracesEndpoint: string } {
  return (
    config.enabled !== false &&
    Boolean(config.tracesEndpoint) &&
    (config.tracesSampleRate ?? 0) > 0
  );
}

/**
 * `Sentry.init` 에 펼쳐 넣는 옵션.
 * - 서버 스팬은 `tracesEndpoint` 로만 보내고 Sentry 서버 트랜잭션은 버린다(오류 이벤트 수집은 그대로)
 * - DSN 이 없는 환경에서도 서버 트레이스가 돌도록 Sentry 는 켜되 전송만 버린다
 * - 나가는 요청에 `traceparent` 를 싣는다(`propagateTraceparent`)
 */
export function sentryOptions(dsn: string | undefined) {
  const config = requireConfig();
  if (!tracesEnabled(config)) {
    return { dsn };
  }
  const attributes = resourceAttributes(config);
  return {
    ...(dsn
      ? { dsn }
      : {
          dsn: "https://otel@sentry.invalid/0",
          transport: () => ({
            flush: () => Promise.resolve(true),
            send: () => Promise.resolve({}),
          }),
        }),
    beforeSendTransaction: () => null,
    openTelemetrySpanProcessors: [
      // Sentry 고정 리소스(service.name=node 등)를 init 의 service·release·environment 로 바꾼다
      new ResourceSpanProcessor(
        createOtlpSpanProcessor(config.tracesEndpoint),
        () => attributes
      ),
    ],
    // Sentry 의 fetch·http 계측은 OTel 전역 전파기를 쓰지 않는다 — 이 옵션이 있어야 나가는 요청에 traceparent 를 싣는다
    propagateTraceparent: true,
    tracesSampleRate: config.tracesSampleRate,
  };
}

/**
 * `Sentry.init` 직후 호출 — W3C 를 뒤에 두어 traceparent 가 sentry-trace 보다 우선.
 * 앱과 Sentry 는 같은 `@opentelemetry/api` 인스턴스를 써야 한다. 버전이 다르면 OTel API 가 전역 등록을
 * 거부해 전파기가 아예 없어진다(들어오는 traceparent·sentry-trace 모두 끊긴다).
 */
export function installW3CPropagator() {
  if (!tracesEnabled(requireConfig())) {
    return;
  }
  propagation.disable();
  const registered = propagation.setGlobalPropagator(
    new CompositePropagator({
      propagators: [
        new SentryPropagator(),
        new SampledTraceContextPropagator(),
      ],
    })
  );
  if (!registered) {
    console.error(
      "[web-observability] 전파기 등록에 실패했습니다. 앱과 Sentry 가 서로 다른 @opentelemetry/api 버전을 쓰고 있을 수 있습니다(`pnpm why @opentelemetry/api` 로 한 버전만 설치되어 있는지 확인)."
    );
  }
}
