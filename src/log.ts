import { AsyncLocalStorage } from "node:async_hooks";

type Fields = Record<string, string | number | boolean | undefined>;

const requestContext = new AsyncLocalStorage<Fields>();

export function redactSensitive(value: string): string {
  return value
    .replace(/\b(?:gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,})\b/g, "[REDACTED]")
    .replace(/\b(Bearer\s+)\S+/gi, "$1[REDACTED]")
    .slice(0, 8_000);
}

function errorInfo(error: unknown, depth = 0): Record<string, unknown> {
  if (error instanceof Error) {
    const info: Record<string, unknown> = {
      type: error.name,
      message: redactSensitive(error.message),
      ...(error.stack ? { stack: redactSensitive(error.stack) } : {}),
    };
    if (depth < 2 && error.cause !== undefined) info.cause = errorInfo(error.cause, depth + 1);
    const code = (error as NodeJS.ErrnoException).code;
    if (code !== undefined) info.code = String(code);
    return info;
  }
  if (error && typeof error === "object") {
    const value = error as Record<string, unknown>;
    const message = typeof value.message === "string" ? value.message : String(error);
    const info: Record<string, unknown> = {
      type: typeof value.name === "string" ? value.name : "Object",
      message: redactSensitive(message),
      ...(typeof value.stack === "string" ? { stack: redactSensitive(value.stack) } : {}),
      ...(typeof value.code === "string" || typeof value.code === "number" ? { code: String(value.code) } : {}),
    };
    if (depth < 2 && value.cause !== undefined) info.cause = errorInfo(value.cause, depth + 1);
    return info;
  }
  return { type: typeof error, message: redactSensitive(String(error)) };
}

function safeFields(fields: Fields): Fields {
  return Object.fromEntries(Object.entries(fields)
    .filter(([, value]) => value !== undefined)
    .map(([key, value]) => [key, typeof value === "string" ? redactSensitive(value) : value]));
}

function emit(level: "info" | "warn" | "error", event: string, fields: Fields, error?: unknown): void {
  const record = {
    timestamp: new Date().toISOString(),
    level,
    event,
    ...safeFields(requestContext.getStore() ?? {}),
    ...safeFields(fields),
    ...(error === undefined ? {} : { error: errorInfo(error) }),
  };
  const line = JSON.stringify(record);
  if (level === "error") console.error(line);
  else if (level === "warn") console.warn(line);
  else console.log(line);
}

export function withLogContext<T>(fields: Fields, fn: () => T): T {
  return requestContext.run({ ...requestContext.getStore(), ...fields }, fn);
}

export function logError(event: string, error: unknown, fields: Fields = {}): void {
  emit("error", event, fields, error);
}

export function logWarn(event: string, error?: unknown, fields: Fields = {}): void {
  emit("warn", event, fields, error);
}

export function logInfo(event: string, fields: Fields = {}): void {
  emit("info", event, fields);
}
