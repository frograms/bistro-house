import type { ReadableSpan } from "@opentelemetry/sdk-trace-base";
import { afterEach, describe, expect, it, vi } from "vitest";

const exported: ReadableSpan[] = [];

vi.mock("@opentelemetry/exporter-trace-otlp-http", () => ({
  OTLPTraceExporter: class {
    export(spans: ReadableSpan[], done: (result: { code: number }) => void) {
      exported.push(...spans);
      done({ code: 0 });
    }

    shutdown() {
      return Promise.resolve();
    }
  },
}));

const { context, propagation, trace } = await import("@opentelemetry/api");
const { setServerConfig } =
  await import("../script/module/server/server-config.ts");
const { startTracing } = await import("../tracing-index.ts");

const CONFIG_KEY = Symbol.for(
  "@watcha-authentic/web-observability/server-config"
);

afterEach(() => {
  delete (globalThis as Record<symbol, unknown>)[CONFIG_KEY];
  exported.length = 0;
  trace.disable();
  propagation.disable();
  context.disable();
});

describe("startTracing", () => {
  it("스팬이 끝날 때의 init 설정으로 service·release·environment 를 싣는다", async () => {
    const { shutdown } = startTracing({
      endpoint: "http://collector/v1/traces",
      isUntracedPath: () => false,
      sampleRate: 1,
    });
    // 트레이서를 먼저 세우고 init 은 나중에 해도(앱이 빌드 시점 release 를 넘기는 경우) 반영된다
    setServerConfig({
      environment: "staging",
      release: "r1",
      service: "tv",
    });
    trace.getTracer("test").startSpan("request").end();
    await shutdown();

    expect(exported).toHaveLength(1);
    expect(exported[0]?.resource.attributes).toMatchObject({
      "deployment.environment.name": "staging",
      "service.name": "tv",
      "service.version": "r1",
    });
    expect(exported[0]?.resource.attributes["host.name"]).toBeDefined();
  });
});
