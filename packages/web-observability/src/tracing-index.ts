/**
 * Sentry 없이 쓰는 서버 트레이서 진입점(/tracing, 서버 전용). Sentry 와 함께 쓰는 앱은 `/sentry` 를 쓴다.
 */
export {
  startTracing,
  type TracingOptions,
} from "./script/module/tracing/node-tracing.ts";
