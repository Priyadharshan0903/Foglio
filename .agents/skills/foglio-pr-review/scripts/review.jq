# Checks findings.json against the diff, works out the score, and writes the comments.

def rubrics: {
  swift: [["design", 20, "Design and ownership"], ["clarity", 15, "Readability"],
    ["swift", 15, "Correctness and Swift"], ["state", 10, "State, concurrency and performance"],
    ["errors", 10, "Error handling"], ["app", 15, "Foglio rules"], ["tests", 15, "Tests"]],
  go: [["design", 20, "Design and modules"], ["clarity", 15, "Readability"],
    ["go", 15, "Correctness and Go"], ["data", 15, "Database and concurrency"],
    ["security", 10, "Access and security"], ["errors", 10, "Errors and logging"], ["tests", 15, "Tests"]]};
def cost: {blocker: 20, major: 8, minor: 3, nit: 0};
def squash: gsub("\\s+"; " ");
def fence($kind): (if contains("```") then "````" else "```" end) as $f | "\($f)\($kind)\n\(rtrimstr("\n"))\n\($f)";

$data[0] as $d | $pr[0] as $p | ($d.rubric // "swift") as $rubric
| (rubrics[$rubric] // error("rubric must be one of: \(rubrics | keys | join(", "))")) as $areas | ($d.findings // []) as $found | ($d.not_applicable // {}) as $skip
| (reduce ($lines | split("\n")[] | select(length > 0) | split("\t")) as $r ({};
    .[(if $r[2] == "removed" then "-" else "+" end) + $r[0] + ":" + $r[1]] = {kind: $r[2], block: $r[3], text: ($r[4:] | join("\t"))})) as $diff

| def problems:
    . as $f | "\"\(.title // "untitled")\"" as $t
    | (("severity", "category", "file", "title", "what", "why", "fix") | select(($f[.] // "") == "") | "\($t): \(.) is missing"),
      (select(cost[$f.severity // ""] == null) | "\($t): severity must be blocker, major, minor or nit"),
      (select([$areas[][0]] | index($f.category // "") | not) | "\($t): unknown category \($f.category)"),
      (if $f.kind == "missing" then select(($f.looked_in // "") == "") | "\($t): say in looked_in where you searched"
       else ($f, ($f.also // [])[]) as $at
         | (if $f.kind == "removed" then "removed" else "added" end) as $want
         | $diff[(if $want == "removed" then "-" else "+" end) + "\($at.file):\($at.line)"] as $line
         | if $line.kind != $want then "\($t): \($at.file):\($at.line) was not \($want) by this PR; older problems go in pre_existing"
           elif ($at.quote // "") == "" or ($line.text | squash | contains($at.quote | squash) | not)
           then "\($t): the quote does not match \($at.file):\($at.line), which is: \($line.text)" else empty end end),
      ($f.suggestion | select(. != null) as $s
         | [range($s.start; $s.end + 1) | $diff["+\($f.file):\(.)"]] as $old
         | if $f.kind == "missing" or $f.kind == "removed" or ($old | length) == 0 or ($s.text | type) != "string" then "\($t): a suggestion needs start, end and text, on an added line"
           elif ($old | any(. == null)) or ($old | map(.block) | unique | length) != 1 then "\($t): the suggestion is outside one block of the diff; use example instead"
           elif ($old | map(.text) | join("\n")) == ($s.text | rtrimstr("\n")) then "\($t): the suggestion changes nothing" else empty end);

  def comment:
    [ "**\(.title)** (\(.severity))", "**What:** \(.what)", "**Why it matters:** \(.why)",
      (.also // [] | select(length > 0) | "**Also in:** " + (map("`\(.file):\(.line)`") | join(", "))),
      "**Suggestion:** \(.fix)",
      (.suggestion // empty | .text | fence("suggestion")),
      (.example // empty | (.language // $rubric) as $l | .code | fence($l)) ] | join("\n\n");

  def list($title): select(. != null and length > 0) | "**\($title)**\n" + (map("- " + .) | join("\n"));

  ([$found[] | problems]
   + [$skip | keys[] as $k | select(([$areas[][0]] | index($k) | not) or any($found[]; .category == $k)) | "not_applicable: \($k) is unknown or has findings"]
   + [select(($d.summary // "") == "") | "summary is missing"]
   + [select(($d.checks // []) == []) | "checks is empty: list what was run, or say why nothing was"]
   + [$found | map(select(.suggestion) | .file as $f | range(.suggestion.start; .suggestion.end + 1) | "\($f):\(.)") | group_by(.)[] | select(length > 1) | "two suggestions change \(.[0]); combine them"]
  ) as $problems
| if $problems != [] then {problems: $problems} else
    [$areas[] | . as [$k, $max, $name]
      | if $skip[$k] then {max: 0, got: 0, row: "| \($name) | n/a | \($skip[$k]) |"}
        else [$found[] | select(.category == $k) | .severity] as $s
          | ([0, $max - ($s | map(cost[.]) | add // 0)] | max) as $got
          | {max: $max, got: $got, row: "| \($name) | \($got)/\($max) | \(
              [("blocker", "major", "minor", "nit") as $x | ($s | map(select(. == $x)) | length) | select(. > 0) | "\(.) \($x)"] | join(", ") | if . == "" then "no findings" else . end) |"} end] as $rows
    | (($rows | map(.max) | add) as $of | if $of == 0 then 0 else (100 * ($rows | map(.got) | add) / $of | round) end) as $raw
    | ($found | map(select(.severity == "blocker")) | length) as $b | ($found | map(select(.severity == "major")) | length) as $m
    | ([$raw, (if $b > 0 then 49 elif $m >= 3 then 69 elif $m > 0 then 84 else 100 end)] | min) as $score
    | (if $score >= 90 then "A" elif $score >= 75 then "B" elif $score >= 60 then "C" else "D" end) as $grade
    | (if $b > 0 then "Do not merge yet" elif $m > 0 then "Fix the major findings first" else "Ready to merge" end) as $verdict
    | {problems: [], score: $score,
       body: ([ "**\($score)/100 (\($grade)). \($verdict).**", $d.summary,
                (select($score < $raw) | "The points add up to \($raw), but the most serious findings limit the score to \($score)."),
                "| Area | Score | Findings |\n|---|---|---|\n" + ($rows | map(.row) | join("\n")),
                ($found[] | select(.kind == "missing") | "---\n\n" + comment),
                ($d.strengths | list("Done well")), ($d.pre_existing | list("Already there before this PR, not scored")),
                ($d.checks | list("Checked")), ($d.not_checked | list("Not checked")) ] | join("\n\n")),
       comments: [$found[] | select(.kind != "missing") | (.suggestion // {start: .line, end: .line}) as $s
         | {path: .file, body: comment}
           + (if .kind == "removed" then {side: "LEFT", line: .line}
              else {side: "RIGHT", line: $s.end} + (if $s.start < $s.end then {start_line: $s.start, start_side: "RIGHT"} else {} end) end)]}
  end
