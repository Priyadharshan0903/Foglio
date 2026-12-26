package signin

import (
	"crypto/rand"
	"crypto/rsa"
	"errors"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/signin/signintest"
	"github.com/golang-jwt/jwt/v5"
)

func verifier(t *testing.T, p *signintest.Provider) *Verifier {
	t.Helper()
	v, err := New(p.URL, signintest.Audience)
	if err != nil {
		t.Fatal(err)
	}
	return v
}

func TestCheck(t *testing.T) {
	p := signintest.New(t)
	v := verifier(t, p)
	claims := p.Claims("maya")
	claims["name"], claims["email"], claims["email_verified"] = "Maya", "maya@example.com", true
	want := Person{p.URL, "maya", "Maya", "maya@example.com"}
	if got, err := v.Check(t.Context(), p.Sign("first", claims)); err != nil || got != want {
		t.Fatalf("got %v, %v", got, err)
	}
	claims["email_verified"] = false
	if got, err := v.Check(t.Context(), p.Sign("first", claims)); err != nil || got.Email != "" {
		t.Fatalf("an unverified email must not be used: %v, %v", got, err)
	}
	several := p.Claims("maya")
	several["aud"] = []string{"https://other.test", signintest.Audience}
	if _, err := v.Check(t.Context(), p.Sign("first", several)); err != nil {
		t.Fatalf("one of several audiences is enough: %v", err)
	}

	with := func(name string, value any) string {
		c := p.Claims("maya")
		if value == nil {
			delete(c, name)
		} else {
			c[name] = value
		}
		return p.Sign("first", c)
	}
	stranger, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	first := map[string]any{"kid": "first"}
	good := strings.Split(p.Sign("first", p.Claims("maya")), ".")
	other := strings.Split(p.Sign("first", p.Claims("theo")), ".")
	for name, token := range map[string]string{
		"missing":         "",
		"device key":      strings.Repeat("a", 64),
		"expired":         with("exp", time.Now().Add(-time.Minute).Unix()),
		"no expiry":       with("exp", nil),
		"not yet valid":   with("nbf", time.Now().Add(time.Hour).Unix()),
		"wrong issuer":    with("iss", "https://other.test"),
		"wrong audience":  with("aud", "https://other.test"),
		"no audience":     with("aud", nil),
		"no subject":      with("sub", nil),
		"blank subject":   with("sub", " "),
		"bound to a key":  with("cnf", map[string]string{"jkt": "thumbprint"}),
		"changed claims":  good[0] + "." + other[1] + "." + good[2],
		"no signature":    good[0] + "." + good[1] + ".",
		"another key":     signintest.SignWith(t, jwt.SigningMethodRS256, stranger, first, p.Claims("maya")),
		"no key ID":       signintest.SignWith(t, jwt.SigningMethodRS256, stranger, nil, p.Claims("maya")),
		"critical header": signintest.SignWith(t, jwt.SigningMethodRS256, stranger, map[string]any{"kid": "first", "crit": []string{"x"}}, p.Claims("maya")),
		"RS512":           signintest.SignWith(t, jwt.SigningMethodRS512, stranger, first, p.Claims("maya")),
		"HS256":           signintest.SignWith(t, jwt.SigningMethodHS256, []byte("secret"), first, p.Claims("maya")),
		"none":            signintest.SignWith(t, jwt.SigningMethodNone, jwt.UnsafeAllowNoneSignatureType, first, p.Claims("maya")),
	} {
		if got, err := v.Check(t.Context(), token); !errors.Is(err, ErrInvalid) || errors.Is(err, ErrUnavailable) || got != (Person{}) {
			t.Errorf("%s: got %v, %v", name, got, err)
		}
	}
}

// The reason goes into the log, and anyone can send a token.
func TestRefusalNeverQuotesTheToken(t *testing.T) {
	p := signintest.New(t)
	v := verifier(t, p)
	p.AddKey("")
	expired, unreadable := p.Claims("maya"), p.Claims("maya")
	expired["exp"], unreadable["exp"] = time.Now().Add(-time.Minute).Unix(), "made-up text"
	for want, token := range map[string]string{
		"invalid access token: token is expired":   p.Sign("first", expired),
		"invalid access token: token is malformed": p.Sign("first", unreadable),
		"invalid access token: missing key ID":     p.Sign("", p.Claims("maya")),
	} {
		if _, err := v.Check(t.Context(), token); err == nil || err.Error() != want {
			t.Errorf("got %q, want %q", err, want)
		}
	}
}

func TestKeys(t *testing.T) {
	p := signintest.New(t)
	v := verifier(t, p)
	now := time.Now()
	v.now = func() time.Time { return now }
	check := func(key string) error {
		t.Helper()
		claims := p.Claims("maya")
		claims["exp"] = now.Add(time.Minute).Unix()
		_, err := v.Check(t.Context(), p.Sign(key, claims))
		return err
	}
	p.SetDown(true)
	if err := check("first"); !errors.Is(err, ErrUnavailable) || errors.Is(err, ErrInvalid) {
		t.Fatalf("a provider that is down must not end a session: %v", err)
	}
	p.SetDown(false)
	now = now.Add(keysRetry)
	var group sync.WaitGroup
	token := p.Sign("first", p.Claims("maya"))
	for range 20 {
		group.Go(func() {
			if _, err := v.Check(t.Context(), token); err != nil {
				t.Error(err)
			}
		})
	}
	group.Wait()
	if p.Fetches() != 1 {
		t.Fatalf("fetched keys %d times, want 1", p.Fetches())
	}

	p.AddKey("second")
	for range 5 {
		if err := check("second"); !errors.Is(err, ErrUnavailable) {
			t.Fatalf("a new key right after a fetch is not known to be bad: %v", err)
		}
	}
	if p.Fetches() != 1 {
		t.Fatal("unknown key IDs must not reach the provider each time")
	}
	now = now.Add(keysRetry)
	if err := check("second"); err != nil || p.Fetches() != 2 {
		t.Fatalf("a new key must work after the wait: %v, %d fetches", err, p.Fetches())
	}

	p.SetDown(true)
	now = now.Add(2 * keysMaxAge)
	if err := check("first"); err != nil {
		t.Fatalf("known keys must work while the provider is down: %v", err)
	}
}

func TestNew(t *testing.T) {
	for _, issuer := range []string{"", "example", "http://example.com", "https://", "https://user@example.com", "https://example.com?x=1"} {
		if _, err := New(issuer, "foglio"); err == nil {
			t.Errorf("accepted issuer %q", issuer)
		}
	}
	if _, err := New("https://example.com", " "); err == nil {
		t.Error("accepted an empty audience")
	}
}
