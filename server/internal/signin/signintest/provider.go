// Package signintest is a sign-in provider for tests.
package signintest

import (
	"crypto/rand"
	"crypto/rsa"
	"encoding/base64"
	"encoding/json"
	"math/big"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

const Audience = "https://api.foglio.test"

type Provider struct {
	URL string

	t       *testing.T
	mu      sync.Mutex
	keys    map[string]*rsa.PrivateKey
	fetches int
	down    bool
}

func New(t *testing.T) *Provider {
	t.Helper()
	p := &Provider{t: t, keys: map[string]*rsa.PrivateKey{}}
	server := httptest.NewServer(http.HandlerFunc(p.serve))
	t.Cleanup(server.Close)
	p.URL = server.URL
	p.AddKey("first")
	return p
}

func (p *Provider) serve(w http.ResponseWriter, r *http.Request) {
	p.mu.Lock()
	defer p.mu.Unlock()
	switch {
	case p.down:
		w.WriteHeader(http.StatusBadGateway)
	case r.URL.Path == "/.well-known/openid-configuration":
		json.NewEncoder(w).Encode(map[string]string{"issuer": p.URL, "jwks_uri": p.URL + "/keys"})
	case r.URL.Path == "/keys":
		p.fetches++
		set := []map[string]string{}
		for id, key := range p.keys {
			set = append(set, map[string]string{"kid": id, "kty": "RSA", "use": "sig", "alg": "RS256",
				"n": base64.RawURLEncoding.EncodeToString(key.N.Bytes()),
				"e": base64.RawURLEncoding.EncodeToString(big.NewInt(int64(key.E)).Bytes())})
		}
		json.NewEncoder(w).Encode(map[string]any{"keys": set})
	default:
		http.NotFound(w, r)
	}
}

func (p *Provider) AddKey(id string) {
	p.t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		p.t.Fatal(err)
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	p.keys[id] = key
}

func (p *Provider) SetDown(down bool) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.down = down
}

func (p *Provider) Fetches() int {
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.fetches
}

// Claims are good for five minutes. Change them to make a token that must be refused.
func (p *Provider) Claims(subject string) jwt.MapClaims {
	return jwt.MapClaims{"iss": p.URL, "aud": Audience, "sub": subject, "exp": time.Now().Add(5 * time.Minute).Unix()}
}

func (p *Provider) Sign(keyID string, claims jwt.MapClaims) string {
	p.t.Helper()
	p.mu.Lock()
	key := p.keys[keyID]
	p.mu.Unlock()
	return SignWith(p.t, jwt.SigningMethodRS256, key, map[string]any{"kid": keyID}, claims)
}

func SignWith(t *testing.T, method jwt.SigningMethod, key any, header map[string]any, claims jwt.MapClaims) string {
	t.Helper()
	token := jwt.NewWithClaims(method, claims)
	for name, value := range header {
		token.Header[name] = value
	}
	signed, err := token.SignedString(key)
	if err != nil {
		t.Fatal(err)
	}
	return signed
}
