type ReviewSuggestion = {
  source: string;
  destination: string;
  changes_name: boolean;
  actionable: boolean;
  confidence: number;
};

export function reviewAction(suggestion: ReviewSuggestion): "move" | "rename" | "keep" {
  if (!suggestion.actionable) return "keep";
  if (!suggestion.changes_name) return "move";
  const windows = /^[A-Za-z]:[\\/]|^\\\\/.test(suggestion.source);
  const normalize = (path: string) => windows ? path.replaceAll("\\", "/").toLowerCase() : path;
  const source = normalize(suggestion.source);
  const parent = source.slice(0, source.lastIndexOf("/"));
  return parent === normalize(suggestion.destination).replace(/\/+$/, "") ? "rename" : "move";
}

export function reviewBadge(suggestion: ReviewSuggestion): string {
  switch (reviewAction(suggestion)) {
    case "rename": return "仅建议改名";
    case "keep": return "保留原位";
    case "move": return `目录匹配度 ${Math.round(suggestion.confidence * 100)}%`;
  }
}
