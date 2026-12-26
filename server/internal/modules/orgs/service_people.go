package orgs

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/signin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
)

const localIssuer = "foglio-local-dev"

// LocalDevice accepts any random key in place of sign-in. It is only for a server on the
// developer's own Mac.
func LocalDevice(_ context.Context, token string) (signin.Person, error) {
	secret, err := hex.DecodeString(token)
	if err != nil || len(secret) != 32 {
		return signin.Person{}, httpapi.NewError(401, "A local device credential is required.")
	}
	hash := sha256.Sum256(secret)
	return signin.Person{Issuer: localIssuer, Subject: hex.EncodeToString(hash[:])}, nil
}

// FindUser gives the router the user behind a request.
func (s *Service) FindUser(ctx context.Context, person signin.Person) (pgtype.UUID, error) {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	user, err := findUser(ctx, database.New(s.pool), person)
	if errors.Is(err, pgx.ErrNoRows) {
		return user, httpapi.Forbidden
	}
	return user, err
}

// findUser also saves someone who signed in. A new device is not saved, and gives
// pgx.ErrNoRows, so an unused key leaves nothing behind.
func findUser(ctx context.Context, q *db.Queries, person signin.Person) (pgtype.UUID, error) {
	if person.Issuer != localIssuer {
		return saveUser(ctx, q, person)
	}
	known, err := q.FindUser(ctx, db.FindUserParams{Issuer: person.Issuer, Subject: person.Subject})
	return known.ID, err
}

// saveUser writes only the first time and when the name or email changed.
func saveUser(ctx context.Context, q *db.Queries, person signin.Person) (pgtype.UUID, error) {
	name, email := shown(person.Name, 120), shown(person.Email, 254)
	known, err := q.FindUser(ctx, db.FindUserParams{Issuer: person.Issuer, Subject: person.Subject})
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return known.ID, err
	}
	if err == nil && (!name.Valid || name == known.Name) && (!email.Valid || email == known.Email) {
		return known.ID, nil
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

func (s *Service) Profile(ctx context.Context, user pgtype.UUID) (profile Profile, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		row, err := q.GetUser(ctx, user)
		profile = Profile{row.ID, row.Name.String, row.Email.String}
		return err
	})
	return profile, err
}
