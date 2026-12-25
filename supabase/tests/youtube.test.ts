// node --experimental-strip-types --test supabase/tests/youtube.test.ts
import test from "node:test";
import assert from "node:assert/strict";
import { collectVotes, parseVote, toMessages } from "../functions/_shared/youtube.ts";

test("parseVote accepts only a clear vote", () => {
  for (const t of ["2", " 2 ", "#2", "voto 2", "Voto #2", "opção 2!", "VOTE 2."]) assert.equal(parseVote(t, 4), 1, t);
  for (const t of ["", "5", "0", "22", "2 a 1", "golaço 2", "2x1", "vai time"]) assert.equal(parseVote(t, 4), null, t);
});
test("collectVotes: one per channel, only after opening", () => {
  const m = (channel: string, text: string, at: string) => ({ id: channel + at, channel, author: "x", photo: null, text, at });
  assert.deepEqual(collectVotes([
    m("a", "1", "2026-01-01T10:00:00Z"), m("a", "2", "2026-01-01T10:06:00Z"), m("a", "3", "2026-01-01T10:07:00Z"),
    m("b", "boa!", "2026-01-01T10:06:00Z"), m("b", "3", "2026-01-01T10:08:00Z"),
  ], 3, "2026-01-01T10:05:00.123456+00:00"), [{ channel: "a", option: 1 }, { channel: "b", option: 2 }]);
});
test("toMessages skips events without text", () => {
  assert.equal(toMessages([{ id: "1", snippet: { type: "chatEndedEvent" } }, { id: "2", snippet: { displayMessage: "oi", publishedAt: "x" }, authorDetails: { channelId: "c", displayName: "Zé" } }]).length, 1);
});
