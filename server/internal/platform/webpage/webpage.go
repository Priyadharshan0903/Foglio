// Package webpage renders the few pages Foglio shows in a browser. They match the
// app's Welcome screen and need no scripts or outside files, so a strict
// Content-Security-Policy can stay in place.
package webpage

import (
	_ "embed"
	"html/template"
	"io"
)

//go:embed page.html
var source string

var page = template.Must(template.New("page").Parse(source))

// Kind picks the mark beside the title. The title always says the same thing in words.
type Kind string

const (
	Plain   Kind = ""
	Done    Kind = "done"
	Waiting Kind = "waiting"
	Problem Kind = "problem"
)

type Page struct {
	Kind        Kind
	Title, Text string
	// Account and Organization show what a connection joins.
	Account, Organization string
	Facts                 []string
	Form                  *Form
	Links                 []Link
	Note                  string
}

// Form is one button that posts one hidden value.
type Form struct{ Action, Name, Value, Button string }

type Link struct{ Name, URL string }

func Render(w io.Writer, p Page) error { return page.Execute(w, p) }
