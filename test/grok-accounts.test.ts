import { beforeEach, describe, expect, it } from "vitest";
import type { StateResponse } from "../src/shared/model";
import { CONTROL_KEY, LEAF_KEY, PERSONAL_KEY, READ_KEY, SESSIONS_KEY, WORK_KEY, WORKTEAM_KEY } from "./fixtures";
import { call, freshStore, ingest, sessionCookie } from "./helpers";

beforeEach(freshStore);

async function state(): Promise<StateResponse> {
  const cookie = await sessionCookie();
  const res = await call("/api/v1/state", { headers: { Cookie: cookie } });
  expect(res.status).toBe(200);
  return res.json<StateResponse>();
}

const snapshot = (account: string, pctUsed: number) => ({
  account,
  pctUsed,
  resetAt: null,
  bots: [],
});

describe("personal and workteam grok-usage keys", () => {
  it("accepts grok-usage for their own account and stores it next to work and leaf", async () => {
    expect((await ingest("grok-usage", snapshot("work", 10), WORK_KEY)).status).toBe(200);
    expect((await ingest("grok-usage", snapshot("leaf", 20), LEAF_KEY)).status).toBe(200);
    expect((await ingest("grok-usage", snapshot("personal", 30), PERSONAL_KEY)).status).toBe(200);
    expect((await ingest("grok-usage", snapshot("workteam", 40), WORKTEAM_KEY)).status).toBe(200);

    const grok = (await state()).grok;
    expect(grok.map((row) => row.account)).toEqual(["work", "leaf", "personal", "workteam"]);
    expect(grok.map((row) => row.pctUsed)).toEqual([10, 20, 30, 40]);
  });

  it("rejects a body whose account does not match the key", async () => {
    expect((await ingest("grok-usage", snapshot("work", 1), PERSONAL_KEY)).status).toBe(403);
    expect((await ingest("grok-usage", snapshot("leaf", 1), WORKTEAM_KEY)).status).toBe(403);
    expect((await ingest("grok-usage", snapshot("personal", 1), WORK_KEY)).status).toBe(403);
    expect((await ingest("grok-usage", snapshot("workteam", 1), LEAF_KEY)).status).toBe(403);
    expect((await ingest("grok-usage", snapshot("personal", 1), WORKTEAM_KEY)).status).toBe(403);
    expect((await state()).grok).toEqual([]);
  });

  it("returns a validation error, not 401, for an authenticated invalid body", async () => {
    const res = await ingest("grok-usage", { account: "personal" }, PERSONAL_KEY);
    expect(res.status).toBeGreaterThanOrEqual(400);
    expect(res.status).toBeLessThan(500);
    expect(res.status).not.toBe(401);
    const team = await ingest("grok-usage", { account: "workteam" }, WORKTEAM_KEY);
    expect(team.status).toBeGreaterThanOrEqual(400);
    expect(team.status).toBeLessThan(500);
    expect(team.status).not.toBe(401);
  });

  it("cannot post bot status, sessions or usage", async () => {
    for (const key of [PERSONAL_KEY, WORKTEAM_KEY]) {
      expect((await ingest("status", { botId: "bot-1", status: "idle" }, key)).status).toBe(401);
      expect((await ingest("sessions", { sessions: [] }, key)).status).toBe(401);
      expect((await ingest("usage", { accounts: [] }, key)).status).toBe(401);
      expect((await ingest("summary", { botId: "bot-1", summary: "hi" }, key)).status).toBe(401);
    }
  });

  it("still refuses grok-usage from sessions, read and control keys", async () => {
    for (const key of [SESSIONS_KEY, READ_KEY, CONTROL_KEY]) {
      expect((await ingest("grok-usage", snapshot("personal", 1), key)).status).toBe(401);
      expect((await ingest("grok-usage", snapshot("work", 1), key)).status).toBe(401);
    }
  });
});
