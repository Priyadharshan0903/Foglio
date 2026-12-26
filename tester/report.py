"""Turns the results into a report that a person can act on."""

import json


def shorten(value, limit=300):
    text = value if isinstance(value, str) else json.dumps(value, ensure_ascii=False)
    text = text.replace("\n", "\\n").replace("`", "'")
    return text if len(text) <= limit else text[:limit] + f"… ({len(text):,} characters)"


def known(results):
    issues = {}
    for scenario, first, _ in results:
        for issue, checks in first.known.items():
            issues.setdefault(issue, []).extend(checks)
    return issues


def summary(version, results):
    broken = [(s, a, b) for s, a, b in results if a.failures]
    lines = [f"{len(results) - len(broken)} of {len(results)} scenarios passed on {version}."]
    for scenario, first, second in broken:
        lines.append(f"\nFAILED  {scenario.title} ({scenario.id})" + ("" if second.failures else ", only the first time"))
        lines += [f"        {f['rule']}: {shorten(f['got'], 160)}" for f in first.failures[:5]]
        if len(first.failures) > 5:
            lines.append(f"        and {len(first.failures) - 5} more")
    for issue, checks in known(results).items():
        open_ones = [rule for rule, right, _ in checks if not right]
        lines.append(f"\nKnown   #{issue}: " + ("; ".join(open_ones) if open_ones else "this looks fixed. Remove known= from its checks."))
    return "\n".join(lines)


def write(version, results, log):
    broken = [(s, a, b) for s, a, b in results if a.failures]
    lines = ["# Foglio tester report", "", f"Tested {version} as Maya and Ben. {len(results) - len(broken)} of {len(results)} scenarios passed.", ""]
    for scenario, first, second in broken:
        again = "It happened again in a second run." if second.failures else "It did not happen in a second run, so timing may matter."
        lines += [f"## {scenario.title}", "", f"Scenario `{scenario.id}`. {again}", "", "| Rule | What happened |", "| --- | --- |"]
        lines += [f"| {f['rule']} | {shorten(f['got']).replace('|', '/')} |" for f in first.failures]
        last = first.failures[0]["after_step"]
        lines += ["", "Steps up to the first one:", ""]
        if last > 15:
            lines.append(f"{last - 15} earlier steps are left out.\n")
        for number, step in list(enumerate(first.steps[:last], 1))[-15:]:
            body = f" `{shorten(step['body'])}`" if step["body"] else ""
            lines += [f"{number}. **{step['who']}** `{step['method']} {step['path']}`{body}", f"   gave {step['status']} `{shorten(step['reply'])}`"]
        lines.append("")
    if issues := known(results):
        lines += ["## Already filed", ""]
        for issue, checks in issues.items():
            lines += [f"- #{issue}: {rule}. {'This works now.' if right else 'Still open, got ' + shorten(got, 80) + '.'}" for rule, right, got in checks]
        lines.append("")
    lines += ["## Scenarios", ""] + [f"- {'Failed' if a.failures else 'Passed'}: {s.title}" for s, a, _ in results]
    if errors := [line for line in log.splitlines() if '"level":"ERROR"' in line]:
        lines += ["", "## Errors in the server's log", "", "```", *(e[:400] for e in errors[:20]), "```"]
    return "\n".join(lines) + "\n"
