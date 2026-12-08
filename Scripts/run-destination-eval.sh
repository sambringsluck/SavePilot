#!/bin/zsh
set -euo pipefail

# Usage: run-destination-eval.sh dev|test [git-revision]
# The same frozen inputs and runner are used for either implementation.
project_dir="${0:A:h:h}"
split=${1:?Specify dev or test}
[[ "$split" == dev || "$split" == test ]]
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT
cd "$project_dir"
sources=()
for name in Models AcademicSubjectClassifier FolderMonitor LearningStore SuggestionEngine; do
    source_file="Sources/SavePilot/$name.swift"
    if (( $# >= 2 )); then
        git show "${2}:$source_file" > "$tmp_dir/$name.swift"
        sources+=("$tmp_dir/$name.swift")
    else
        sources+=("$source_file")
    fi
done
swiftc -O "${sources[@]}" Scripts/destination-eval.swift -o "$tmp_dir/eval"
"$tmp_dir/eval" Scripts/destination-cases.tsv "$split"
