package httpapi

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"net/http"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/signin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
)

// authenticate finds out who sent a bearer token, which is empty when there was none.
type authenticate func(ctx context.Context, token string) (signin.Person, error)

const localIssuer = "foglio-local-dev"

// localDevice accepts any random key. It is only for a server on the developer's own Mac.
func localDevice(_ context.Context, token string) (signin.Person, error) {
	secret, err := hex.DecodeString(token)
	if err != nil || len(secret) != 32 {
		return signin.Person{}, &apiError{401, "A local device credential is required."}
	}
	hash := sha256.Sum256(secret)
	return signin.Person{Issuer: localIssuer, Subject: hex.EncodeToString(hash[:])}, nil
}

// findUser saves a signed-in person the first time and when their name or email changes.
// A new device is saved only on its first write, so an unused key leaves nothing behind.
func findUser(ctx context.Context, q *db.Queries, person signin.Person, route string) (pgtype.UUID, error) {
	name, email := shown(person.Name, 120), shown(person.Email, 254)
	known, err := q.FindUser(ctx, db.FindUserParams{Issuer: person.Issuer, Subject: person.Subject})
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return known.ID, err
	}
	if err == nil && (!name.Valid || name == known.Name) && (!email.Valid || email == known.Email) {
		return known.ID, nil
	}
	if person.Issuer == localIssuer && route != "POST /v1/orgs" && route != "POST /v1/invites/accept" {
		return known.ID, pgx.ErrNoRows
	}
	return q.SaveUser(ctx, db.SaveUserParams{Issuer: person.Issuer, Subject: person.Subject, Name: name, Email: email})
}

// shown leaves out text that would be unsafe or too long to show to teammates.
func shown(s string, limit int) pgtype.Text {
	s = strings.TrimSpace(s)
	valid := s != "" && utf8.ValidString(s) && utf8.RuneCountInString(s) <= limit && !strings.ContainsFunc(s, unicode.IsControl)
	if !valid {
		return pgtype.Text{}
	}
	return pgtype.Text{String: s, Valid: true}
}

type profile struct {
	ID    pgtype.UUID `json:"id"`
	Name  string      `json:"name,omitempty"`
	Email string      `json:"email,omitempty"`
}

func showProfile(r *http.Request, q *db.Queries, user pgtype.UUID) (any, error) {
	row, err := q.GetUser(r.Context(), user)
	return profile{row.ID, row.Name.String, row.Email.String}, err
}
