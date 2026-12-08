#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
split=${1:?Specify dev, test, or mechanism}
[[ "$split" == dev || "$split" == test || "$split" == mechanism ]]
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT
cd "$project_dir"
sources=()
for name in Models AcademicSubjectClassifier MarkdownContentNormalizer AdvancedExtractors ContentExtractor FolderMonitor EvidenceRanker FolderKnowledgeIndex; do
    source_file="Sources/SavePilot/$name.swift"
    if (( $# >= 2 )); then
        git show "${2}:$source_file" > "$tmp_dir/$name.swift"
        sources+=("$tmp_dir/$name.swift")
    else
        sources+=("$source_file")
    fi
done
swiftc "${sources[@]}" Scripts/hypergraph-ablation.swift -o "$tmp_dir/eval"
"$tmp_dir/eval" "$split"
