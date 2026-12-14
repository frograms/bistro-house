import { OTLPTraceExporter } from "@opentelemetry/exporter-trace-otlp-http";
import { BatchSpanProcessor } from "@opentelemetry/sdk-trace-base";

/** OTLP/HTTP 로 서버 스팬을 묶어 보내는 처리기(/sentry 전용 — 앱 Sentry 의 OTel SDK 메이저에 맞춘 peer 를 쓴다) */
export function createOtlpSpanProcessor(endpoint: string) {
  return new BatchSpanProcessor(new OTLPTraceExporter({ url: endpoint }));
}
