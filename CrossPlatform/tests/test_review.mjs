import assert from "node:assert/strict";
import test from "node:test";
import { editedAction, effectiveFileName, reviewAction, reviewBadge } from "../Desktop/src/review.ts";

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

const draftCases = [
  ["POSIX sibling/parent", "/inbox/scan.pdf", "/archive/../inbox/.", "scan.pdf", "确认保留", "保留原位和原名"],
  ["different normalized folder", "/inbox/scan.pdf", "/drafts/../archive/.", "final.pdf", "确认移动并改名", "移至「archive」并改名"],
  ["POSIX root", "/inbox/scan.pdf", "/archive/../../", "scan.pdf", "确认移动", "移至「/」"],
  ["root-level file", "/scan.pdf", "/drafts/..", "final.pdf", "确认改名", "在原目录改名"],
  ["Windows separators and case", "C:\\Inbox\\scan.PDF", "c:/ARCHIVE/../Inbox/.", "scan", "确认保留", "保留原位和原名"],
  ["Windows drive root", "C:\\inbox\\scan.pdf", "D:\\..\\.", "scan.pdf", "确认移动", "移至「D:\\」"],
  ["UNC share cannot traverse above root", "\\\\host\\share\\scan.pdf", "\\\\HOST\\share\\a\\..\\..", "final.pdf", "确认改名", "在原目录改名"],
  ["preserved extension", "/inbox/scan.pdf", "/inbox", "scan.docx", "确认保留", "保留原位和原名"],
  ["no extension on source", "/inbox/notes", "/inbox", "notes.md", "确认改名", "在原目录改名"],
  ["POSIX case", "/inbox/scan.pdf", "/Inbox", "scan.pdf", "确认移动", "移至「Inbox」"],
  ["home expansion belongs to engine", "/inbox/scan.pdf", "~/inbox", "scan.pdf", "确认存放", "按填写的目录存放"],
  ["relative path belongs to engine", "/inbox/scan.pdf", "../inbox", "scan.pdf", "确认存放", "按填写的目录存放"],
];
for (const [label, source, destination, name, confirm, title] of draftCases) {
  test("edited action: " + label, () => {
    const draft = editedAction(source, destination, name);
    assert.deepEqual([draft.confirm, draft.title], [confirm, title]);
  });
}


test("the explicit confirmation labels, IPC operation and effective filename agree", () => {
  const name = "notes.pdf", source = "/inbox/" + name;
  for (const [folder, draft, kind, finalName] of [
    ["/inbox", "notes.docx", "keep", name],
    ["/inbox", "chosen", "rename", "chosen.pdf"],
    ["/archive", name, "move", name],
    ["/archive", "chosen", "move-and-rename", "chosen.pdf"],
    ["~/archive", name, "organize", name],
  ]) {
    assert.equal(editedAction(source, folder, draft).kind, kind);
    assert.equal(effectiveFileName(source, draft), finalName);
  }
});
