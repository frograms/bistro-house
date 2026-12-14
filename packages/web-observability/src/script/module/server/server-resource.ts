// SDK 클래스는 쓰지 않는다(타입만) — /sentry·/tracing 이 서로 다른 메이저의 OTel SDK 와 함께 쓴다
import type { Context } from "@opentelemetry/api";
import type {
  ReadableSpan,
  Span,
  SpanProcessor,
} from "@opentelemetry/sdk-trace-base";

type SpanResource = ReadableSpan["resource"];
type ResourceOverride = Record<string, string>;

// 앱 설정으로 바꿀 때 함께 빼는 리소스 키(Sentry 가 고정하는 값)
const REPLACED_RESOURCE_KEYS = new Set([
  "service.namespace",
  "service.version",
]);

function overrideProperty<T extends object>(
  target: T,
  key: PropertyKey,
  value: unknown
): T {
  return new Proxy(target, {
    get: (t, k, receiver) => (k === key ? value : Reflect.get(t, k, receiver)),
  });
}

/**
 * 스팬 리소스의 service·release·environment 를 `getAttributes()` 값으로 바꿔 넘기는 처리기.
 * `getAttributes()` 가 undefined 면(아직 `O11y.init` 전) 그대로 넘긴다.
 */
export class ResourceSpanProcessor implements SpanProcessor {
  private readonly resources = new WeakMap<
    SpanResource,
    { override: ResourceOverride; resource: SpanResource }
  >();

  constructor(
    private readonly delegate: SpanProcessor,
    private readonly getAttributes: () => ResourceOverride | undefined
  ) {}

  forceFlush() {
    return this.delegate.forceFlush();
  }

  onEnd(span: ReadableSpan) {
    const override = this.getAttributes();
    this.delegate.onEnd(
      override
        ? overrideProperty(
            span,
            "resource",
            this.resolve(span.resource, override)
          )
        : span
    );
  }

  onStart(span: Span, parentContext: Context) {
    this.delegate.onStart(span, parentContext);
  }

  shutdown() {
    return this.delegate.shutdown();
  }

  private resolve(resource: SpanResource, override: ResourceOverride) {
    const cached = this.resources.get(resource);
    if (cached?.override === override) {
      return cached.resource;
    }
    const kept = Object.entries(resource.attributes).filter(
      ([key]) => !REPLACED_RESOURCE_KEYS.has(key)
    );
    const replaced = overrideProperty(resource, "attributes", {
      ...Object.fromEntries(kept),
      ...override,
    });
    this.resources.set(resource, { override, resource: replaced });
    return replaced;
  }
}
