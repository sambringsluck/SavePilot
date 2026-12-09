type ReviewSuggestion = {
  source: string;
  destination: string;
  changes_name: boolean;
  actionable: boolean;
  confidence: number;
};

function isWindowsPath(source: string): boolean {
  return /^[A-Za-z]:[\\/]|^[\\/]{2}[^\\/]/.test(source);
}

export function parentFolder(source: string): string {
  const slash = isWindowsPath(source) ? Math.max(source.lastIndexOf("/"), source.lastIndexOf("\\")) : source.lastIndexOf("/");
  if (slash < 0) return ".";
  if (slash === 0 || (slash === 2 && /^[A-Za-z]:/.test(source))) return source.slice(0, slash + 1);
  return source.slice(0, slash);
}

// The renderer can compare absolute paths lexically. Relative and home paths
// belong to the sidecar's working directory and user, so leave those unresolved.
function absoluteFolder(path: string, windows: boolean): { key: string; label: string } | undefined {
  const value = windows ? path.replaceAll("\\", "/") : path;
  const root = windows
    ? value.match(/^(?:[A-Za-z]:\/|\/\/[^/]+\/[^/]+(?:\/|$))/)?.[0]
    : value.startsWith("/") ? "/" : undefined;
  if (!root) return undefined;
  const parts: string[] = [];
  for (const part of value.slice(root.length).split("/")) {
    if (part === "..") parts.pop();
    else if (part && part !== ".") parts.push(part);
  }
  const normalized = root.replace(/\/$/, "") + "/" + parts.join("/");
  const rootLabel = windows ? root.replaceAll("/", "\\") : root;
  return { key: windows ? normalized.toLowerCase() : normalized, label: parts.at(-1) ?? rootLabel };
}

function extension(name: string): string {
  const dot = name.lastIndexOf(".");
  return dot > 0 && dot < name.length - 1 ? name.slice(dot) : "";
}

function fileLeaf(path: string, windows: boolean): string {
  return (windows ? path.replaceAll("\\", "/") : path).split("/").filter(Boolean).at(-1) ?? "";
}

export function effectiveFileName(source: string, name: string): string {
  const windows = isWindowsPath(source);
  const original = fileLeaf(source, windows);
  const requested = fileLeaf(name, windows);
  // confirm_move retains the source extension even when the edited name omits or changes it.
  const sourceSuffix = extension(original), newSuffix = extension(requested);
  return sourceSuffix && sourceSuffix.toLowerCase() !== newSuffix.toLowerCase()
    ? requested.slice(0, requested.length - newSuffix.length) + sourceSuffix : requested;
}

export function editedAction(source: string, destination: string, name: string) {
  const windows = isWindowsPath(source);
  const target = absoluteFolder(destination, windows);
  if (!target) return { kind: "organize", title: "按填写的目录存放", confirm: "确认存放", keep: "保留原文件" };
  const originalFolder = absoluteFolder(parentFolder(source), windows);
  const move = originalFolder?.key !== target.key;
  const original = fileLeaf(source, windows);
  const finalName = effectiveFileName(source, name);
  const rename = windows ? original.toLowerCase() !== finalName.toLowerCase() : original !== finalName;
  if (move && rename) return { kind: "move-and-rename", title: `移至「${target.label}」并改名`, confirm: "确认移动并改名", keep: "保留原位和原名" };
  if (move) return { kind: "move", title: `移至「${target.label}」`, confirm: "确认移动", keep: "保留原位" };
  if (rename) return { kind: "rename", title: "在原目录改名", confirm: "确认改名", keep: "保留原名" };
  return { kind: "keep", title: "保留原位和原名", confirm: "确认保留", keep: "" };
}

export function reviewAction(suggestion: ReviewSuggestion): "move" | "rename" | "keep" {
  if (!suggestion.actionable) return "keep";
  if (!suggestion.changes_name) return "move";
  const windows = isWindowsPath(suggestion.source);
  const parent = absoluteFolder(parentFolder(suggestion.source), windows);
  const target = absoluteFolder(suggestion.destination, windows);
  return parent && parent.key === target?.key ? "rename" : "move";
}

export function reviewBadge(suggestion: ReviewSuggestion): string {
  switch (reviewAction(suggestion)) {
    case "rename": return "仅建议改名";
    case "keep": return "保留原位";
    case "move": return `目录匹配度 ${Math.round(suggestion.confidence * 100)}%`;
  }
}
