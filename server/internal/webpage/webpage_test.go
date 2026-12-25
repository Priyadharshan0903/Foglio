package webpage

import (
	"strings"
	"testing"
)

func render(t *testing.T, p Page) string {
	t.Helper()
	var out strings.Builder
	if err := Render(&out, p); err != nil {
		t.Fatal(err)
	}
	return out.String()
}

// Names come from GitHub and from people, and the form carries a secret.
func TestPageEscapesNamesAndKeepsTheForm(t *testing.T) {
	const hostile = `<script>alert(1)</script>"`
	out := render(t, Page{Title: hostile, Text: hostile, Account: hostile, Organization: hostile, Facts: []string{hostile}, Note: hostile,
		Links: []Link{{hostile, "javascript:alert(1)"}},
		Form:  &Form{Action: "https://github.com/settings/apps/new?state=a", Name: "manifest", Value: `{"name":"Foglio"}`, Button: "Continue"}})
	if strings.Contains(out, "<script") || strings.Contains(out, "javascript:") {
		t.Fatalf("a name reached the page as markup: %s", out)
	}
	for _, want := range []string{`action="https://github.com/settings/apps/new?state=a"`, `name="manifest" value="{&#34;name&#34;:&#34;Foglio&#34;}"`, "Continue</button>"} {
		if !strings.Contains(out, want) {
			t.Errorf("missing %s", want)
		}
	}
}

// The server's Content-Security-Policy blocks all of these.
func TestPageNeedsNoOutsideFiles(t *testing.T) {
	for _, kind := range []Kind{Plain, Done, Waiting, Problem} {
		out := render(t, Page{Kind: kind, Title: "Title", Text: "Text"})
		for _, blocked := range []string{"<script", "<img", "<link", "src=", "@import", "url(", " style="} {
			if strings.Contains(out, blocked) {
				t.Errorf("%q page uses %s", kind, blocked)
			}
		}
		if strings.Contains(out, "<form") || strings.Contains(out, `class="card"`) {
			t.Errorf("%q page has an empty card or form", kind)
		}
	}
}
