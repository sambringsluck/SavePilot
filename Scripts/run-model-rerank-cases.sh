#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
sources=(Sources/SavePilot/{Models,AcademicSubjectClassifier,MarkdownContentNormalizer,AdvancedExtractors,ContentExtractor,FolderMonitor,EvidenceRanker,FolderKnowledgeIndex,DocumentRelationshipEngine,OllamaRecommender}.swift)
flags=()
if [[ ${1:-} == --baseline ]]; then
  shift
  base_sources=()
  for src in "${sources[@]}"; do
    git show "beb8234:$src" > "$scratch/${src:t}"
    base_sources+=("$scratch/${src:t}")
  done
  sources=("${base_sources[@]}")
  flags=(-D BASELINE_JUDGE)
fi
swiftc "${flags[@]}" "${sources[@]}" Scripts/model-rerank-cases.swift -o "$scratch/eval"
"$scratch/eval" "$@"
