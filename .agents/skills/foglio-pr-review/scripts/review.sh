#!/usr/bin/env bash
# Collects a pull request, checks and scores findings.json, and posts line comments.
#
#   review.sh collect 28 DIR      a pull request (or a branch name, compared with main)
#   review.sh preview DIR         check findings.json, print the score and every comment
#   review.sh suggest DIR         apply the suggested changes to DIR/suggested, to test them
#   review.sh post DIR            post the comments as one review, without approving
#
# Needs git, gh and jq. Never changes the user's checkout.
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }
for tool in git gh jq; do command -v "$tool" >/dev/null || die "$tool is not installed"; done
RULES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/review.jq"

# One row per diff line: file, line, added|context|removed, block, text.
# Counting down from the hunk header keeps content such as "+++ x" from looking like a file name.
diff_lines() {
  awk 'BEGIN { OFS = "\t" }
    old <= 0 && new <= 0 {
      if (/^--- a\//) { file = substr($0, 7); sub(/\t$/, "", file) }
      if (/^\+\+\+ b\//) { file = substr($0, 7); sub(/\t$/, "", file) }
      if (/^@@ /) {
        split($2, a, ","); split($3, b, ","); block++
        o = -a[1]; n = b[1] + 0; old = (a[2] == "" ? 1 : a[2]); new = (b[2] == "" ? 1 : b[2])
      }
      next
    }
    /^\+/ { print file, n++, "added", block, substr($0, 2); new--; next }
    /^-/ { print file, o++, "removed", block, substr($0, 2); old--; next }
    /^\\/ { next }
    { print file, n++, "context", block, substr($0, 2); o++; old--; new-- }' "$1"
}

collect() {
  local target="$1" dir="$2" base head ref
  [ -z "$(ls -A "$dir" 2>/dev/null)" ] || die "$dir is not empty; choose a new folder"
  mkdir -p "$dir/head"
  if [[ "$target" =~ ^[0-9]+$ ]]; then
    gh pr view "$target" --json number,title,body,state,baseRefName,headRefOid,mergeCommit,url > "$dir/pr.json"
    if [ "$(jq -r .state "$dir/pr.json")" = MERGED ]; then
      head=$(jq -r .mergeCommit.oid "$dir/pr.json"); git fetch -q origin "$head"; base=$(git rev-parse "$head^1")
    else
      # A stacked PR is compared with its own base branch, not main.
      head=$(jq -r .headRefOid "$dir/pr.json"); ref=$(jq -r .baseRefName "$dir/pr.json")
      git fetch -q origin "refs/pull/$target/head"; git fetch -q origin "+refs/heads/$ref:refs/remotes/origin/$ref"
      base=$(git merge-base "origin/$ref" "$head")
    fi
  else
    head=$(git rev-parse "$target"); base=$(git merge-base origin/main "$head")
    jq -n --arg t "$(git log -1 --format=%s "$head")" '{title: $t}' > "$dir/pr.json"
  fi
  jq --arg b "$base" --arg h "$head" '. + {base: $b, head: $h}' "$dir/pr.json" > "$dir/pr.tmp" && mv "$dir/pr.tmp" "$dir/pr.json"
  git -c core.quotePath=false diff -M --no-color --no-ext-diff "$base" "$head" > "$dir/diff.patch"
  [ -s "$dir/diff.patch" ] || die "nothing changed between base and head"
  git archive "$head" | tar -x -C "$dir/head"
  diff_lines "$dir/diff.patch" > "$dir/lines.tsv"

  jq -r '"# \(.title)\nbase \(.base[:7]), head \(.head[:7])\n"' "$dir/pr.json"
  git diff -M --stat=140 "$base" "$head"
  echo; echo "Places to look (not findings):"
  awk -F'\t' '$3 == "added" && $1 ~ /^Sources\/.*\.swift$/ { print $1 ":" $2 "  " $5 }' "$dir/lines.tsv" |
    grep -E 'try[!?]|as!|[])A-Za-z0-9_]!([].) ,]|$)|DispatchQueue|Task(\.detached)? *\{|@unchecked|nonisolated\(unsafe\)|[^A-Za-z]Date\(\)|Color\.[a-z]+|\.system\(size|AnyView|Formatter\(\)|onTapGesture|UserDefaults\.standard|print\(|TODO|FIXME' |
    cut -c1-170 | head -60 || true
  awk -F'\t' '$3 == "added" && $1 ~ /^server\/.*\.(go|sql)$/ && $1 !~ /_test\.go$|\/database\/db\// { print $1 ":" $2 "  " $5 }' "$dir/lines.tsv" |
    grep -E '(^|[^A-Za-z])_(, _)? :?= |context\.(Background|TODO)\(\)|time\.Sleep|go func|[^A-Za-z]go [a-z][A-Za-z.]*\(|panic\(|nolint|err\.Error\(\)|fmt\.Errorf|os\.(Getenv|LookupEnv)|http\.(Get|Post|DefaultClient)|Sprintf\(.*(SELECT|INSERT|UPDATE|DELETE)|SELECT \*|DROP |NOT NULL|pgx\.BeginFunc|TODO|FIXME' |
    cut -c1-170 | head -60 || true
  echo; echo "Read before building this PR:"
  cut -f1 "$dir/lines.tsv" | sort -u | grep -E '^(scripts/|\.github/|Makefile|Package\.swift|server/(Dockerfile|go\.mod|sqlc\.yaml))' || echo "nothing"
}

# Writes review.json (score, summary, comments) or stops with every problem found.
check() {
  local dir="$1" file
  [ -f "$dir/findings.json" ] || die "write $dir/findings.json first"
  jq -n -f "$RULES" --slurpfile data "$dir/findings.json" --slurpfile pr "$dir/pr.json" \
    --rawfile lines "$dir/lines.tsv" > "$dir/review.json" || die "findings.json could not be read"
  jq -r '.findings[] | select(.kind == "missing") | .file // empty' "$dir/findings.json" | while read -r file; do
    [ -e "$dir/head/$file" ] || die "$file does not exist in this PR"
  done
  if jq -e '.problems | length > 0' "$dir/review.json" >/dev/null; then
    jq -r '.problems[] | "error: " + .' "$dir/review.json" >&2; exit 1
  fi
}

preview() {
  check "$1"
  jq -r '.body, (.comments[] | "\n---\n### On \(.path):\(if .start_line then "\(.start_line)-" else "" end)\(.line)\n\n\(.body)")' \
    "$1/review.json" | tee "$1/review.md"
  echo; echo "Nothing was posted."
}

suggest() {
  local dir="$1" file start end target
  check "$dir"
  rm -rf "$dir/suggested"; mkdir "$dir/suggested"
  # A copied Swift build cache only works at its old path.
  tar -C "$dir/head" --exclude .build --exclude node_modules -cf - . | tar -C "$dir/suggested" -xf -
  # From the bottom up, so earlier line numbers stay correct.
  jq -r '[.findings[] | select(.suggestion)] | sort_by(-.suggestion.start)[] | [.file, .suggestion.start, .suggestion.end] | @tsv' \
    "$dir/findings.json" | while IFS=$'\t' read -r file start end; do
    target="$dir/suggested/$file"
    { head -n $((start - 1)) "$target"
      jq -r --arg f "$file" --argjson s "$start" \
        '.findings[] | select(.file == $f and .suggestion.start == $s) | .suggestion.text | rtrimstr("\n")' "$dir/findings.json"
      tail -n +$((end + 1)) "$target"; } > "$dir/patched"
    cat "$dir/patched" > "$target"; rm "$dir/patched"
    echo "applied $file:$start-$end"
  done
  echo "Build and test in $dir/suggested before showing the suggestions to anyone."
}

post() {
  local dir="$1" repo number
  check "$dir"
  number=$(jq -r '.number // empty' "$dir/pr.json"); [ -n "$number" ] || die "this review is of a branch, not a pull request"
  repo=$(jq -r '.url | capture("github.com/(?<r>[^/]+/[^/]+)/").r' "$dir/pr.json")
  gh api "repos/$repo/pulls/$number" > "$dir/now.json"
  [ "$(jq -r .state "$dir/now.json")" = open ] || die "the pull request is no longer open"
  [ "$(jq -r .head.sha "$dir/now.json")" = "$(jq -r .head "$dir/pr.json")" ] ||
    die "the pull request has new commits since this review; collect and review it again"
  gh api "repos/$repo/pulls/$number/comments?per_page=100" > "$dir/existing.json"
  # A comment with the same file and heading is already there.
  jq --slurpfile old "$dir/existing.json" --arg sha "$(jq -r .head "$dir/pr.json")" '
    [$old[0][] | .path + (.body | split("\n")[0] | rtrimstr("\r"))] as $seen
    | {commit_id: $sha, event: "COMMENT", body, all: (.comments | length),
       comments: [.comments[] | select((.path + (.body | split("\n")[0])) as $k | $seen | index([$k]) | not)]}' \
    "$dir/review.json" > "$dir/payload.json"
  if jq -e '.all > 0 and (.comments | length) == 0' "$dir/payload.json" >/dev/null; then
    echo "Every comment is already on the pull request. Nothing was posted."; return
  fi
  jq 'del(.all)' "$dir/payload.json" | gh api "repos/$repo/pulls/$number/reviews" --method POST --input - > "$dir/posted.json"
  jq -r --slurpfile p "$dir/payload.json" '"Posted \($p[0].comments | length) of \($p[0].all) line comments: \(.html_url)"' "$dir/posted.json"
}

case "${1:-}:$#" in
  collect:3) collect "$2" "$3" ;;
  preview:2|suggest:2|post:2) "$1" "$2" ;;
  *) sed -n '2,9s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"; exit 2 ;;
esac
