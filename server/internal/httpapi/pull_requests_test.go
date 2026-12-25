package httpapi

import (
	"slices"
	"strings"
	"testing"
)

func TestTicketRefs(t *testing.T) {
	for text, want := range map[string]string{
		"[PLAT-42]": "PLAT-42", "Resolves PLAT-42 and PLAT-43": "PLAT-42 PLAT-43", "PLAT-42 PLAT-43,PLAT-42": "PLAT-42 PLAT-43",
		"feature/plat-42-member-directory": "PLAT-42", "feature-plat-42": "PLAT-42", "plat-42_search": "PLAT-42",
		"PLAT-420": "PLAT-420", "XPLAT-42": "XPLAT-42", "": "", "#16": "", "PLAT-?": "", "PLAT-0": "", "PLAT-042": "",
		"PLAT-42a": "", "éPLAT-42": "", "ABCDEFGHIJKLMNOP-42": "", "PLAT-" + strings.Repeat("9", 30): "",
	} {
		if got := strings.Join(ticketRefs(text), " "); got != want {
			t.Errorf("%q gave %q, want %q", text, got, want)
		}
	}
	if got := ticketRefs("Search plat-1", "PLAT-2", "plat-1/x"); !slices.Equal(got, []string{"PLAT-1", "PLAT-2"}) {
		t.Errorf("title, description and branch gave %v", got)
	}
	var many strings.Builder
	for range 60 {
		many.WriteString("A" + strings.Repeat("B", many.Len()%7) + "-1" + strings.Repeat("0", many.Len()%11) + " ")
	}
	if got := ticketRefs(many.String()); len(got) > maxTicketRefs {
		t.Errorf("kept %d references", len(got))
	}
}

func TestPullRequestURL(t *testing.T) {
	for raw, want := range map[string]bool{
		"https://github.com/studio/app/pull/42": true, " https://GitHub.com/studio/app/pull/42/files?w=1#diff ": true,
		"http://github.com/studio/app/pull/42": false, "https://github.com/studio/app/issues/42": false,
		"https://github.com.evil.test/studio/app/pull/42": false, "https://x@github.com/studio/app/pull/42": false,
		"https://github.com/studio/app/pull/0": false, "https://github.com/studio/app/pull/42x": false, "studio/app#42": false, "": false,
	} {
		name, number, ok := parsePullRequestURL(raw)
		if ok != want || (ok && (name != "studio/app" || number != 42)) {
			t.Errorf("%q gave %q %d %v", raw, name, number, ok)
		}
	}
}
