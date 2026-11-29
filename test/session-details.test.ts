import { beforeEach, describe, expect, it } from "vitest";
import { parseSessionsPayload } from "../src/lib/validate";
import type { StateResponse } from "../src/shared/model";
import { READ_KEY, SESSIONS_KEY } from "./fixtures";
import { CHIEF, call, freshStore, ingest } from "./helpers";

beforeEach(freshStore);

function session(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    id: "sess-1",
    tool: "t3",
    title: "Session details",
    status: "running",
    startedAt: Date.now() - 60_000,
    updatedAt: Date.now(),
    alive: true,
    lastSeenAt: Date.now(),
    ownerBotId: CHIEF,
    account: "claudeMax",
    ...overrides,
  };
}

function details(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    task: "Add click-to-open session details to the Monitor view.",
    plan: [
      { text: "Worker: validate details", state: "done" },
      { text: "Mac app: details panel", state: "current" },
      { text: "Screenshots", state: "pending" },
      { text: "Old approach", state: "failed" },
    ],
    activity: [
      { at: Date.now(), kind: "tool", text: "Run the Worker tests", tool: "Bash" },
      { at: Date.now() - 5_000, kind: "message", text: "Worker tests pass.", tool: null },
      { at: null, kind: "error", text: "Edit failed: string not found", tool: "Edit" },
    ],
    worktree: "bot-fleet-monitor-feat-session-details-wt",
    provider: "claude",
    runtimeMode: "full-access",
    fastMode: null,
    contextUsed: 81_000,
    contextMax: 200_000,
    tokens: { input: 1200, output: 3400, cacheRead: 560_000, cacheWrite: 12_000 },
    costUsd: 4.871,
    costSource: "estimate",
    review: {
      round: 1,
      rounds: 5,
      target: 9,
      status: "reviewing",
      verdict: null,
      scores: [{ name: "Opus", score: 9, round: 1, status: "done" }],
      blockers: null,
    },
    ...overrides,
  };
}

async function readState(): Promise<StateResponse> {
  const res = await call("/api/v1/state", { headers: { Authorization: `Bearer ${READ_KEY}` } });
  expect(res.status).toBe(200);
  return await res.json<StateResponse>();
}

describe("session details", () => {
  it("stores details and returns them in /api/v1/state", async () => {
    const res = await ingest("sessions", { sessions: [session({ details: details() })] }, SESSIONS_KEY);
    expect(res.status).toBe(200);
    const got = (await readState()).sessions[0]?.details;
    expect(got).toMatchObject({
      task: "Add click-to-open session details to the Monitor view.",
      runtimeMode: "full-access",
      contextUsed: 81_000,
      tokens: { input: 1200, output: 3400, cacheRead: 560_000, cacheWrite: 12_000 },
      costUsd: 4.87,
      costSource: "estimate",
      fastMode: null,
      review: { round: 1, rounds: 5, target: 9, blockers: null },
    });
    expect(got?.plan.map((step) => step.state)).toEqual(["done", "current", "pending", "failed"]);
    expect(got?.activity[2]).toMatchObject({ at: null, kind: "error", tool: "Edit" });
  });

  it("keeps old payloads exactly as before: no details key", async () => {
    expect((await ingest("sessions", { sessions: [session()] }, SESSIONS_KEY)).status).toBe(200);
    const stored = (await readState()).sessions[0];
    expect(stored).toBeDefined();
    expect(stored && "details" in stored).toBe(false);
    expect(parseSessionsPayload({ sessions: [session({ details: null })] }).sessions[0]).not.toHaveProperty("details");
  });

  it("fills missing fields with null or empty lists, never a made-up value", () => {
    const got = parseSessionsPayload({ sessions: [session({ details: {} })] }).sessions[0]?.details;
    expect(got).toEqual({
      task: null,
      plan: [],
      activity: [],
      worktree: null,
      provider: null,
      runtimeMode: null,
      fastMode: null,
      contextUsed: null,
      contextMax: null,
      tokens: null,
      costUsd: null,
      costSource: null,
      review: null,
    });
    const empty = parseSessionsPayload({ sessions: [session({ details: details({ tokens: {} }) })] });
    expect(empty.sessions[0]?.details?.tokens).toBeNull();
  });

  it("labels a cost reported or estimate, and an unlabelled cost as an estimate", () => {
    const parse = (patch: Record<string, unknown>) =>
      parseSessionsPayload({ sessions: [session({ details: details(patch) })] }).sessions[0]?.details;
    expect(parse({ costUsd: 1.5, costSource: "reported" })).toMatchObject({ costUsd: 1.5, costSource: "reported" });
    expect(parse({ costUsd: 1.5, costSource: null })).toMatchObject({ costUsd: 1.5, costSource: "estimate" });
    expect(parse({ costUsd: 0, costSource: undefined })).toMatchObject({ costUsd: 0, costSource: "estimate" });
    expect(parse({ costUsd: null, costSource: "reported" })).toMatchObject({ costUsd: null, costSource: null });
    expect(() => parse({ costUsd: 1, costSource: "guess" })).toThrow();
  });

  it("truncates long text and keeps the previous snapshot on a bad body", async () => {
    const long = parseSessionsPayload({
      sessions: [session({ details: details({ task: "x".repeat(500), activity: [{ kind: "message", text: "y".repeat(400) }] }) })],
    }).sessions[0]?.details;
    expect(Array.from(long?.task ?? "")).toHaveLength(280);
    expect(Array.from(long?.activity[0]?.text ?? "")).toHaveLength(160);

    expect((await ingest("sessions", { sessions: [session({ details: details() })] }, SESSIONS_KEY)).status).toBe(200);
    const bad: Record<string, unknown>[] = [
      { extra: 1 },
      { plan: [{ text: "x", state: "doing" }] },
      { plan: Array.from({ length: 31 }, () => ({ text: "x", state: "done" })) },
      { activity: [{ kind: "thought", text: "x" }] },
      { activity: Array.from({ length: 21 }, () => ({ kind: "tool", text: "x" })) },
      { activity: [{ kind: "tool", text: "" }] },
      { tokens: { input: -1 } },
      { tokens: { input: 1, other: 2 } },
      { costUsd: "1.20" },
      { fastMode: "yes" },
      { review: { scores: [{ name: "Opus", score: 101 }] } },
      { review: { blockers: "none" } },
    ];
    for (const patch of bad) {
      const res = await ingest("sessions", { sessions: [session({ id: "sess-2", details: details(patch) })] }, SESSIONS_KEY);
      expect(res.status, JSON.stringify(patch)).toBe(400);
    }
    expect((await ingest("sessions", { sessions: [session({ details: "nope" })] }, SESSIONS_KEY)).status).toBe(400);
    const kept = await readState();
    expect(kept.sessions.map((s) => s.id)).toEqual(["sess-1"]);
    expect(kept.sessions[0]?.details?.task).toBe("Add click-to-open session details to the Monitor view.");
  });

  it("rejects a credential anywhere in the details", async () => {
    const token = `ghp_${"a1B2".repeat(8)}`;
    const leaks: Record<string, unknown>[] = [
      { task: `use ${token}` },
      { plan: [{ text: `push with ${token}`, state: "done" }] },
      { activity: [{ kind: "tool", text: `curl -H "Authorization: Bearer ${"Z".repeat(24)}"`, tool: "Bash" }] },
      { review: { blockers: [`leaked ${token}`] } },
    ];
    for (const patch of leaks) {
      const res = await ingest("sessions", { sessions: [session({ details: details(patch) })] }, SESSIONS_KEY);
      expect(res.status, JSON.stringify(Object.keys(patch))).toBe(400);
      const body = await res.text();
      expect(body).toContain("secret_rejected");
      expect(body).not.toContain(token);
    }
  });
});
