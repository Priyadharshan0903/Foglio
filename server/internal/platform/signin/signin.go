// Package signin checks the access tokens people get from an OpenID Connect provider.
package signin

import (
	"context"
	"crypto/rsa"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

var (
	// ErrInvalid means the person has to sign in again.
	ErrInvalid = errors.New("invalid access token")
	// ErrUnavailable means the token could not be checked, so it may still be good.
	ErrUnavailable = errors.New("sign-in provider is unavailable")

	errCritical   = errors.New("unsupported critical header")
	errNoKeyID    = errors.New("missing key ID")
	errUnknownKey = errors.New("unknown key")
)

const (
	keysMaxAge = time.Hour
	// Anyone can send a made-up key ID, so this limits how often one reaches the provider.
	keysRetry = 30 * time.Second
	clockSkew = 30 * time.Second
)

// Person is who a token belongs to. Only Issuer and Subject together identify someone.
// Name and Email are for display, and are empty when the token does not carry them.
type Person struct{ Issuer, Subject, Name, Email string }

type Verifier struct {
	issuer string
	parser *jwt.Parser
	client *http.Client
	now    func() time.Time

	fetching sync.Mutex
	mu       sync.RWMutex
	keys     map[string]*rsa.PublicKey
	fetched  time.Time
	tried    time.Time
}

// New does not contact the provider, so the server can start while it is down.
func New(issuer, audience string) (*Verifier, error) {
	if !secure(issuer) {
		return nil, errors.New("the issuer must be an https address")
	}
	if strings.TrimSpace(audience) == "" {
		return nil, errors.New("the audience is required")
	}
	v := &Verifier{issuer: issuer, now: time.Now, client: &http.Client{
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}}
	v.parser = jwt.NewParser(jwt.WithValidMethods([]string{"RS256"}), jwt.WithIssuer(issuer), jwt.WithAudience(audience),
		jwt.WithExpirationRequired(), jwt.WithLeeway(clockSkew), jwt.WithTimeFunc(func() time.Time { return v.now() }))
	return v, nil
}

type claims struct {
	jwt.RegisteredClaims
	Name          string          `json:"name"`
	Email         string          `json:"email"`
	EmailVerified any             `json:"email_verified"`
	Confirmation  json.RawMessage `json:"cnf"`
}

// Check returns ErrInvalid or ErrUnavailable, wrapped with a reason that is safe to log.
func (v *Verifier) Check(ctx context.Context, token string) (Person, error) {
	var c claims
	_, err := v.parser.ParseWithClaims(token, &c, func(t *jwt.Token) (any, error) {
		if _, found := t.Header["crit"]; found {
			return nil, errCritical
		}
		id, _ := t.Header["kid"].(string)
		if id == "" {
			return nil, errNoKeyID
		}
		return v.key(ctx, id)
	})
	switch {
	case errors.Is(err, ErrUnavailable):
		return Person{}, err
	case err != nil:
		return Person{}, refused(err)
	case strings.TrimSpace(c.Subject) == "":
		return Person{}, fmt.Errorf("%w: missing subject", ErrInvalid)
	case len(c.Confirmation) > 0:
		// Such a token is only good together with a proof, which this server cannot check.
		return Person{}, fmt.Errorf("%w: bound to a key", ErrInvalid)
	}
	if c.EmailVerified == false || c.EmailVerified == "false" {
		c.Email = ""
	}
	return Person{v.issuer, c.Subject, c.Name, c.Email}, nil
}

// refused names the check that failed. The library's own text can quote the token, and
// anyone can send one.
func refused(err error) error {
	for _, known := range []error{errCritical, errNoKeyID, errUnknownKey, jwt.ErrTokenExpired, jwt.ErrTokenNotValidYet,
		jwt.ErrTokenInvalidIssuer, jwt.ErrTokenInvalidAudience, jwt.ErrTokenRequiredClaimMissing,
		jwt.ErrTokenSignatureInvalid, jwt.ErrTokenMalformed, jwt.ErrTokenUnverifiable} {
		if errors.Is(err, known) {
			return fmt.Errorf("%w: %w", ErrInvalid, known)
		}
	}
	return ErrInvalid
}

func (v *Verifier) cached(id string) (key *rsa.PublicKey, fresh bool) {
	v.mu.RLock()
	defer v.mu.RUnlock()
	return v.keys[id], v.now().Sub(v.fetched) < keysMaxAge
}

// key keeps using a known key while the provider is down.
func (v *Verifier) key(ctx context.Context, id string) (*rsa.PublicKey, error) {
	if key, fresh := v.cached(id); key != nil && fresh {
		return key, nil
	}
	v.fetching.Lock()
	defer v.fetching.Unlock()
	key, fresh := v.cached(id)
	if key != nil && fresh {
		return key, nil
	}
	if v.now().Sub(v.tried) < keysRetry {
		if key != nil {
			return key, nil
		}
		return nil, fmt.Errorf("%w: unknown key, asked too recently", ErrUnavailable)
	}
	v.tried = v.now()
	keys, err := v.fetch(ctx)
	if err != nil {
		if key != nil {
			return key, nil
		}
		return nil, fmt.Errorf("%w: %w", ErrUnavailable, err)
	}
	v.mu.Lock()
	v.keys, v.fetched = keys, v.now()
	v.mu.Unlock()
	if key = keys[id]; key == nil {
		return nil, errUnknownKey
	}
	return key, nil
}

// fetch outlives the request that needed it, because others wait for the same keys.
func (v *Verifier) fetch(ctx context.Context) (map[string]*rsa.PublicKey, error) {
	ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 5*time.Second)
	defer cancel()
	var provider struct {
		Issuer string `json:"issuer"`
		Keys   string `json:"jwks_uri"`
	}
	if err := v.get(ctx, strings.TrimSuffix(v.issuer, "/")+"/.well-known/openid-configuration", &provider); err != nil {
		return nil, err
	}
	if provider.Issuer != v.issuer || !secure(provider.Keys) {
		return nil, errors.New("the provider's configuration does not match the issuer")
	}
	var set struct {
		Keys []struct {
			ID       string `json:"kid"`
			Type     string `json:"kty"`
			Use      string `json:"use"`
			Alg      string `json:"alg"`
			Modulus  string `json:"n"`
			Exponent string `json:"e"`
		} `json:"keys"`
	}
	if err := v.get(ctx, provider.Keys, &set); err != nil {
		return nil, err
	}
	keys := make(map[string]*rsa.PublicKey)
	for _, k := range set.Keys {
		if k.ID == "" || k.Type != "RSA" || (k.Use != "" && k.Use != "sig") || (k.Alg != "" && k.Alg != "RS256") {
			continue
		}
		n, nErr := base64.RawURLEncoding.DecodeString(k.Modulus)
		e, eErr := base64.RawURLEncoding.DecodeString(k.Exponent)
		if nErr != nil || eErr != nil || len(e) == 0 || len(e) > 4 {
			continue
		}
		key := &rsa.PublicKey{N: new(big.Int).SetBytes(n), E: int(new(big.Int).SetBytes(e).Int64())}
		if key.N.BitLen() >= 2048 && key.E >= 3 && key.E%2 == 1 {
			keys[k.ID] = key
		}
	}
	if len(keys) == 0 {
		return nil, errors.New("the provider has no usable keys")
	}
	return keys, nil
}

func (v *Verifier) get(ctx context.Context, address string, into any) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
	if err != nil {
		return err
	}
	res, err := v.client.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return fmt.Errorf("%s answered %d", address, res.StatusCode)
	}
	return json.NewDecoder(io.LimitReader(res.Body, 1<<20)).Decode(into)
}

// secure allows plain http only on this computer, for tests and local providers.
func secure(address string) bool {
	u, err := url.Parse(address)
	if err != nil || u.Host == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" {
		return false
	}
	ip := net.ParseIP(u.Hostname())
	return u.Scheme == "https" || (u.Scheme == "http" && (u.Hostname() == "localhost" || (ip != nil && ip.IsLoopback())))
}
