package database

import (
	"bytes"
	"context"
	"errors"
	"log/slog"
	"strings"
	"testing"
	"time"
)

func TestLogDelay(t *testing.T) {
	for name, tc := range map[string]struct {
		delay time.Duration
		err   error
		first bool
		want  string
	}{
		"near, at the start":  {2 * time.Millisecond, nil, true, `"level":"INFO","msg":"database delay measured","ms":2`},
		"near, later":         {2 * time.Millisecond, nil, false, ""},
		"far, at the start":   {140 * time.Millisecond, nil, true, `"level":"WARN","msg":"database is slow`},
		"far, later":          {140 * time.Millisecond, nil, false, `"ms":140`},
		"no answer":           {0, context.DeadlineExceeded, false, `"cause":"timed out"`},
		"no private details":  {0, errors.New("private-dsn"), true, `"cause":"*errors.errorString"`},
		"just below the line": {slowDelay - 1, nil, false, ""},
		"on the line":         {slowDelay, nil, false, `"level":"WARN"`},
	} {
		var logs bytes.Buffer
		logDelay(t.Context(), slog.New(slog.NewJSONHandler(&logs, nil)), tc.delay, tc.err, tc.first)
		if got := logs.String(); !strings.Contains(got, tc.want) || (tc.want == "" && got != "") || strings.Contains(got, "private") {
			t.Errorf("%s: logged %q", name, got)
		}
	}
}

func TestMeasureDelay(t *testing.T) {
	calls := 0
	if _, err := measureDelay(t.Context(), func(ctx context.Context) error {
		calls++
		if _, ok := ctx.Deadline(); !ok {
			t.Error("the check needs a deadline")
		}
		return nil
	}); err != nil || calls != 3 {
		t.Errorf("asked %d times: %v", calls, err)
	}
	failed := errors.New("no database")
	if _, err := measureDelay(t.Context(), func(context.Context) error { return failed }); !errors.Is(err, failed) {
		t.Errorf("got %v", err)
	}
}
