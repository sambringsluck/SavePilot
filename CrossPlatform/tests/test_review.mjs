import assert from "node:assert/strict";
import test from "node:test";
import { reviewAction, reviewBadge } from "../Desktop/src/review.ts";

const cases = [
  ["rename in place", "/inbox/scan.txt", "/inbox", true, true, "rename", "仅建议改名"],
  ["abstain", "/inbox/notes.txt", "/inbox", false, false, "keep", "保留原位"],
  ["move and rename", "/inbox/scan.txt", "/archive", true, true, "move", "目录匹配度 85%"],
  ["Windows drive", "C:\\Inbox\\scan.txt", "c:\\inbox\\", true, true, "rename", "仅建议改名"],
  ["Windows share", "\\\\host\\share\\scan.txt", "\\\\host\\share\\", true, true, "rename", "仅建议改名"],
  ["POSIX root", "/scan.txt", "/", true, true, "rename", "仅建议改名"],
];
for (const [label, source, destination, changes_name, actionable, action, badge] of cases) {
  test(label, () => {
    const s = { source, destination, changes_name, actionable, confidence: 0.85 };
    assert.equal(reviewAction(s), action);
    assert.equal(reviewBadge(s), badge);
  });
}

import { ReviewQueue } from "../Desktop/src/reviewQueue.ts";
const row = (source, revision = "v1", actionable = true) => ({ source, revision, actionable });

test("late scan and watcher results cannot resurrect a keep or collision-renamed destination", () => {
  const q = new ReviewQueue();
  const scan = q.begin();
  const watch = q.begin("C:\\Inbox\\Notes.txt");
  q.handled("c:/Inbox/Notes.txt", "v1");
  q.handled("C:\\Inbox\\chosen 2.txt", "v2");
  q.scan([row("C:\\Inbox\\Notes.txt"), row("C:\\Inbox\\chosen 2.txt", "v2")], scan);
  q.publish("C:\\Inbox\\Notes.txt", row("C:\\Inbox\\Notes.txt"), watch);
  assert.deepEqual(q.items, []);
  q.end(watch);
  q.end(scan);
  const updated = q.begin("C:\\Inbox\\Notes.txt");
  q.publish("C:\\Inbox\\Notes.txt", row("C:\\Inbox\\Notes.txt", "v3"), updated);
  assert.equal(q.items[0].revision, "v3");
  q.end(updated);
});

test("a capped scan preserves an out-of-range pending row and the selected suggestion", () => {
  const q = new ReviewQueue();
  const existing = row("/inbox/oldest.txt");
  const selected = row("/inbox/selected.txt");
  const watch = q.begin();
  q.scan([selected, existing], watch);
  q.end(watch);
  const scan = q.begin();
  q.scan([row(selected.source), ...Array.from({ length: 119 }, (_, i) => row(`/inbox/${i}.txt`))], scan);
  q.end(scan);
  assert.equal(q.items.length, 121);
  assert.strictEqual(q.items.find(s => s.source === selected.source), selected);
  assert.ok(q.items.includes(existing));
});

test("late scans cannot reinstate old revisions or discard a newer edit", () => {
  const q = new ReviewQueue();
  const path = "/inbox/edited";
  const firstScan = q.begin();
  const watch = q.begin(path);
  q.publish(path, row(path, "v2"), watch);
  q.end(watch);
  q.scan([row(path, "v1", false)], firstScan);
  assert.deepEqual(q.items, [row(path, "v2")]);
  q.end(firstScan);
  q.handled(path, "v1");
  assert.deepEqual(q.items, [row(path, "v2")]);
  const deletion = q.begin(path);
  q.publish(path, null, deletion);
  assert.deepEqual(q.items, []);
  q.end(deletion);
});
