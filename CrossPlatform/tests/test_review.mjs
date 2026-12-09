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
