import { test } from "node:test";
import assert from "node:assert/strict";
import { logError, withLogContext } from "../src/log.js";

test("error logs include correlation context and redact credentials", () => {
  const original = console.error;
  let line = "";
  console.error = (value?: unknown) => { line = String(value); };
  try {
    withLogContext({ requestId: "request-1", path: "/api/pr/acme/shop/5/submit" }, () => {
      logError("http.request_failed", new Error("Authorization: Bearer ghp_abcdefghijklmnopqrstuvwxyz123456"), { method: "POST" });
    });
  } finally {
    console.error = original;
  }

  const record = JSON.parse(line);
  assert.equal(record.requestId, "request-1");
  assert.equal(record.path, "/api/pr/acme/shop/5/submit");
  assert.equal(record.event, "http.request_failed");
  assert.match(record.error.stack, /REDACTED/);
  assert.doesNotMatch(line, /ghp_abcdefghijklmnopqrstuvwxyz123456/);
});
