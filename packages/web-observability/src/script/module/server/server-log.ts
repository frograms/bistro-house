import type { SpanContext } from "@opentelemetry/api";
import { trace } from "@opentelemetry/api";

import type {
  Attributes,
  Context,
  Logger,
} from "../../type/observability-types.ts";
import {
  contextAttributes,
  EXCEPTION_SOURCE,
  exceptionAttributes,
  isIgnoredError,
} from "../../util/attribute-utils.ts";
import { getServerConfig } from "./server-config.ts";
import { getRequestStore, requestAttributes } from "./server-context.ts";
import { recordExceptionOnActiveSpan } from "./server-span.ts";

type Level = keyof Logger;

const SEVERITY: Record<Level, number> = {
  debug: 0,
  error: 3,
  info: 1,
  warn: 2,
};

/**
 * 같은 요청에서 이미 남긴 예외 객체인지 확인하고, 아니면 남긴 것으로 표시한다.
 * 더 높은 레벨로 다시 오면(warn 뒤 error) 실패가 묻히지 않게 남긴다.
 * 프로세스 전역으로 막으면 여러 요청이 공유하는 오류 객체가 첫 요청에만 남으므로 요청 단위로만 막는다.
 * 샘플링·필터 전에 표시한다. 뒤에 표시하면 샘플링에서 빠진 오류를 다시 추첨해 sampleRate 보다 많이 남는다.
 */
function checkAlreadyLogged(level: Level, error: unknown) {
  const loggedErrors = getRequestStore()?.loggedErrors;
  if (!loggedErrors || typeof error !== "object" || error === null) {
    return false;
  }
  const previous = loggedErrors.get(error);
  if (previous && SEVERITY[previous] >= SEVERITY[level]) {
    return true;
  }
  loggedErrors.set(error, level);
  return false;
}

/** trace_id·span_id 를 포함한 구조화 JSON 한 줄을 stdout 으로 쓴다(수집은 컨테이너 로그 수집기가 맡는다) */
export function writeJsonLog(
  level: Level,
  logger: string,
  message: string,
  fields: Attributes,
  spanContext: SpanContext | undefined = trace.getActiveSpan()?.spanContext()
) {
  process.stdout.write(
    `${JSON.stringify({
      /* eslint-disable camelcase -- 로그 수집기가 읽는 필드명(trace_id·span_id) */
      level,
      logger,
      message,
      span_id: spanContext?.spanId,
      timestamp: new Date().toISOString(),
      trace_id: spanContext?.traceId,
      /* eslint-enable camelcase */
      ...fields,
    })}\n`
  );
}

/**
 * 서버 로그. 문자열이면 메시지 로그(`logger: "app"`), 그 밖의 값이면 예외 로그(`logger: "app.exception"`).
 * 스팬은 건드리지 않는다 — 앱이 처리하고 정상 응답한 오류로 서버 스팬이 ERROR 가 되지 않게 한다(OTel semconv Recording errors).
 * 처리 안 된 예외·거절(`asException`)만 활성 스팬에 `recordException` + 상태 ERROR 로 남긴다.
 * `sessionContext` 안이면 `session.id`·`user.id` 를 붙인다(예외는 `beforeSend` 전에 붙인다).
 * 앱이 남기는 예외는 요청마다 같은 객체를 한 번만 남긴다. 처리 안 된 예외·거절은 항상 남긴다.
 * `init` 전에도 동작한다(설정이 없으면 기본값).
 */
export function writeServerLog(
  level: Level,
  messageOrError: unknown,
  context: Context = {},
  asException = false
) {
  const config = getServerConfig();
  if (config?.enabled === false) {
    return;
  }
  const attributes = {
    ...contextAttributes(context),
    ...requestAttributes(getRequestStore()),
  };
  // 처리 안 된 예외·거절은 이유가 문자열이어도 예외로 남긴다
  if (!asException && typeof messageOrError === "string") {
    writeJsonLog(level, "app", messageOrError, attributes);
    return;
  }
  if (!asException && checkAlreadyLogged(level, messageOrError)) {
    return;
  }
  if (Math.random() >= (config?.sampleRate ?? 1)) {
    return;
  }
  let record = {
    attributes: {
      "event.name": "exception",
      ...exceptionAttributes(messageOrError),
      ...attributes,
    } as Attributes,
    error: messageOrError,
  };
  if (isIgnoredError(record.attributes, config?.ignoreErrors)) {
    return;
  }
  if (config?.beforeSend) {
    const result = config.beforeSend(record);
    if (!result) {
      return;
    }
    record = result;
  }
  const spanContext =
    (asException ? recordExceptionOnActiveSpan(messageOrError) : undefined) ??
    trace.getActiveSpan()?.spanContext();
  writeJsonLog(
    level,
    "app.exception",
    String(record.attributes["exception.message"] ?? "exception"),
    record.attributes,
    spanContext
  );
}

const REPORTED = Symbol.for("@watcha-authentic/web-observability/reported");

function markReported(error: unknown) {
  if (typeof error === "object" && error !== null) {
    (error as Record<symbol, boolean>)[REPORTED] = true;
  }
}

function wasReported(error: unknown) {
  return (
    typeof error === "object" &&
    error !== null &&
    (error as Record<symbol, boolean>)[REPORTED] === true
  );
}

/** `--unhandled-rejections` 모드. 지정이 없으면 Node 기본(throw) */
function unhandledRejectionsMode() {
  const flags = [
    ...process.execArgv,
    ...(process.env.NODE_OPTIONS ?? "").split(/\s+/),
  ];
  const flag = flags.find((arg) => arg.startsWith("--unhandled-rejections="));
  return flag?.split("=")[1] ?? "throw";
}

/**
 * 프로세스에서 처리되지 않은 오류를 보고한다(Sentry Node 의 onUncaughtException·onUnhandledRejection 자리).
 * 다른 처리기(Sentry 등)를 앞뒤 어느 쪽에 등록해도 프로세스 동작(종료 여부)은 바꾸지 않는다.
 * - 처리 안 된 예외: `uncaughtExceptionMonitor` 로만 듣는다(일반 리스너를 달면 Node 가 종료하지 않게 된다)
 * - 처리 안 된 거절: 리스너를 달면 Node 기본 동작(예외로 바꿔 종료)이 사라지므로,
 *   거절 시점에 다른 리스너가 없으면 Node 기본(`throw` 모드)처럼 예외로 다시 던진다
 */
export function captureUncaughtErrors() {
  process.on("uncaughtExceptionMonitor", (error, origin) => {
    if (!wasReported(error)) {
      writeServerLog(
        "error",
        error,
        {
          [EXCEPTION_SOURCE]:
            origin === "unhandledRejection"
              ? "node.unhandled_rejection"
              : "node.uncaught_exception",
        },
        true
      );
    }
  });
  process.on("unhandledRejection", (reason) => {
    writeServerLog(
      "error",
      reason,
      { [EXCEPTION_SOURCE]: "node.unhandled_rejection" },
      true
    );
    if (
      process.listenerCount("unhandledRejection") === 1 &&
      unhandledRejectionsMode() === "throw"
    ) {
      const error =
        reason instanceof Error
          ? reason
          : Object.assign(
              new Error(
                `This error originated either by throwing inside of an async function without a catch block, or by rejecting a promise which was not handled with .catch(). The promise rejected with the reason "${String(reason)}".`
              ),
              { code: "ERR_UNHANDLED_REJECTION" }
            );
      markReported(error);
      throw error;
    }
  });
}

/** express 와 맞는 최소 타입(express 를 의존성으로 두지 않는다) */
type AccessLogRequest = {
  get(name: string): string | undefined;
  method: string;
  originalUrl: string;
};
type AccessLogResponse = {
  headersSent: boolean;
  once(event: "close" | "finish", listener: () => void): unknown;
  statusCode: number;
};

function accessLogLevel(status: number | undefined): Level {
  if (status === undefined) {
    return "warn";
  }
  return status >= 500 ? "error" : "info";
}

/**
 * trace_id·span_id 를 포함한 구조화 JSON 액세스 로그 미들웨어(쿼리 문자열 제외).
 * 진입 시점의 서버 스팬·요청 저장소를 기억해 응답 종료 후에도 trace_id·span_id·세션 ID·사용자를 남긴다.
 * 세션 ID·사용자를 남기려면 `sessionContext` 뒤에 연결한다.
 */
export function jsonAccessLog<
  Req extends AccessLogRequest,
  Res extends AccessLogResponse,
>(skip: (req: Req) => boolean) {
  return (req: Req, res: Res, next: () => void) => {
    if (skip(req)) {
      next();
      return;
    }
    const spanContext = trace.getActiveSpan()?.spanContext();
    // 응답 중 setUser 로 바뀐 사용자도 남도록 저장소 객체를 기억한다
    const store = getRequestStore();
    const start = process.hrtime.bigint();
    let logged = false;
    // 응답 헤더를 보내기 전에 연결이 끊기면 상태 없이 aborted 로 남긴다.
    // 메시지는 패턴 집계가 되도록 고정 문장으로 두고, 메서드·경로·상태는 필드로만 남긴다
    const log = () => {
      if (logged) {
        return;
      }
      logged = true;
      const status = res.headersSent ? res.statusCode : undefined;
      const path = req.originalUrl.split("?")[0] ?? req.originalUrl;
      const duration = Number(process.hrtime.bigint() - start) / 1e6;
      writeJsonLog(
        accessLogLevel(status),
        "http.access",
        status === undefined
          ? "HTTP request aborted"
          : "HTTP request completed",
        {
          "event.name": "http.server.request",
          "http.request.method": req.method,
          "http.response.status_code": status,
          "http.server.request.duration_ms": Math.round(duration * 1000) / 1000,
          "url.path": path,
          "user_agent.original": req.get("user-agent"),
          ...requestAttributes(store),
        },
        spanContext
      );
    };
    res.once("finish", log);
    res.once("close", log);
    next();
  };
}
