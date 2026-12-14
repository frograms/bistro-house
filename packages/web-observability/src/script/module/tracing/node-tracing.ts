import { OTLPTraceExporter } from "@opentelemetry/exporter-trace-otlp-http";
import {
  defaultResource,
  detectResources,
  envDetector,
  hostDetector,
  processDetector,
} from "@opentelemetry/resources";
import {
  BatchSpanProcessor,
  NodeTracerProvider,
  ParentBasedSampler,
  TraceIdRatioBasedSampler,
} from "@opentelemetry/sdk-trace-node";

import type { ServerOptions } from "../../type/observability-types.ts";
import { resourceAttributes } from "../../util/attribute-utils.ts";
import { getServerConfig } from "../server/server-config.ts";
import { instrumentIncomingHttp } from "../server/server-http.ts";
import { SampledTraceContextPropagator } from "../server/server-propagator.ts";
import { ResourceSpanProcessor } from "../server/server-resource.ts";

/** `startTracing` 옵션 */
export type TracingOptions = {
  /** OTLP/HTTP 트레이스 엔드포인트(예: `http://collector:4318/v1/traces`) */
  endpoint: string;
  /** 들어오는 요청 중 계측에서 뺄 경로(`createPathMatcher` 결과 등) */
  isUntracedPath: (url: string) => boolean;
  /** 루트 요청 비율(0~1). 상위에서 샘플된 요청은 그 결정을 따른다 */
  sampleRate: number;
};

let lastConfig: ServerOptions | undefined;
let lastAttributes: Record<string, string> | undefined;

// 설정이 바뀔 때만 새로 만들어 ResourceSpanProcessor 의 리소스 캐시가 맞게 한다
function configAttributes() {
  const config = getServerConfig();
  if (config !== lastConfig) {
    lastConfig = config;
    lastAttributes = config && resourceAttributes(config);
  }
  return lastAttributes;
}

/**
 * Sentry 없이 서버 트레이서를 세운다(Sentry 를 쓰면 `/sentry` 를 쓴다).
 * 트레이서·부모 기반 비율 샘플러·W3C 전파기(샘플된 요청만)·OTLP 전송·들어오는 요청 HTTP 계측을 등록한다.
 * http 모듈을 계측하므로 앱이 http 를 불러오기 전(`node -r` 등)에 호출한다.
 * service·release·environment 는 스팬이 끝날 때의 `O11y.init` 설정을 쓴다 — 빌드 시점에만 아는 release 를 앱 코드가 나중에 `init` 으로 넘겨도 된다.
 * 반환값의 `shutdown` 은 남은 스팬을 보내고 멈춘다(종료 신호 처리는 앱이 정한다).
 */
export function startTracing({
  endpoint,
  isUntracedPath,
  sampleRate,
}: TracingOptions) {
  const provider = new NodeTracerProvider({
    resource: defaultResource().merge(
      detectResources({
        detectors: [envDetector, hostDetector, processDetector],
      })
    ),
    sampler: new ParentBasedSampler({
      root: new TraceIdRatioBasedSampler(sampleRate),
    }),
    spanProcessors: [
      new ResourceSpanProcessor(
        new BatchSpanProcessor(new OTLPTraceExporter({ url: endpoint })),
        configAttributes
      ),
    ],
  });
  provider.register({ propagator: new SampledTraceContextPropagator() });
  instrumentIncomingHttp(isUntracedPath);
  return { shutdown: () => provider.shutdown() };
}
