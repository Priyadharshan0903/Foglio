package github

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"slices"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/githubapp"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

var (
	errExpired     = httpapi.NewError(400, "This link has expired or was already used. Go back to Foglio and choose Connect GitHub again.")
	errNotApproved = httpapi.NewError(400, "Foglio needs your approval on GitHub. Go back to Foglio to try again.")
	errCannotCheck = httpapi.NewError(403, "GitHub didn’t let Foglio check whether you own this account. If it uses single sign-on, sign in to it on GitHub first. Otherwise, the Foglio app needs permission to read organization members.")
	errNotOwner    = httpapi.NewError(403, "Only an owner of this GitHub account can connect it. Ask one of them to connect it to Foglio.")
)

func secretToken() (token string, hash []byte) {
	var secret [32]byte
	rand.Read(secret[:])
	token = base64.RawURLEncoding.EncodeToString(secret[:])
	return token, tokenHash(token)
}

func tokenHash(token string) []byte {
	sum := sha256.Sum256([]byte(token))
	return sum[:]
}

// Connect returns the address that signs the person in before anything else. GitHub's
// install page never returns to Foglio when the app is already installed, so Approve has
// to look for that first.
func (s *Service) Connect(ctx context.Context, org, user pgtype.UUID) (url string, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		role, err := orgRole(ctx, q, org, user)
		if err != nil {
			return err
		}
		if role != "owner" {
			return errOwnersOnly
		}
		if s.app == nil {
			return errOff
		}
		state, hash := secretToken()
		verifier, _ := secretToken()
		url = s.app.AuthorizeURL(state, verifier)
		return q.StartGitHubConnection(ctx, db.StartGitHubConnectionParams{StateHash: hash, OrgID: org, UserID: user, Verifier: verifier})
	})
	return url, err
}

// ChooseAccount returns GitHub's sign-in address again. The installation ID can be made
// up, so GitHub is asked who this person is before it is used.
func (s *Service) ChooseAccount(ctx context.Context, state string, installation int64) (url string, err error) {
	verifier, err := database.New(s.pool).SetConnectionInstallation(ctx, db.SetConnectionInstallationParams{StateHash: tokenHash(state),
		InstallationID: pgtype.Int8{Int64: installation, Valid: true}})
	if err != nil {
		return "", ifMissing(err, errExpired)
	}
	return s.app.AuthorizeURL(state, verifier), nil
}

// Approve checks that the person who came back from GitHub owns the account they chose.
func (s *Service) Approve(ctx context.Context, state, code string) (Approval, error) {
	q, hash := database.New(s.pool), tokenHash(state)
	attempt, err := q.FindConnection(ctx, hash)
	if err != nil {
		return Approval{}, ifMissing(err, errExpired)
	}
	if code == "" {
		return Approval{}, errNotApproved
	}
	token, err := s.app.UserToken(ctx, code, attempt.Verifier)
	if err != nil {
		return Approval{}, s.unreachable(ctx, err)
	}
	if attempt.InstallationID == 0 {
		return s.accounts(ctx, state, token, attempt.OrgID)
	}
	found, err := s.app.Installation(ctx, attempt.InstallationID)
	if err != nil && !errors.Is(err, githubapp.ErrNotFound) {
		return Approval{}, s.unreachable(ctx, err)
	}
	if found.Suspended || len(found.Repositories) == 0 {
		return Approval{}, errNothingShared
	}
	allowed, err := s.app.OwnsAccount(ctx, token, found)
	if errors.Is(err, githubapp.ErrRefused) {
		s.logger.WarnContext(ctx, "github owner check refused", "installation", found.ID)
		return Approval{}, errCannotCheck
	}
	if err != nil {
		return Approval{}, s.unreachable(ctx, err)
	}
	if !allowed {
		return Approval{}, errNotOwner
	}
	confirm, confirmHash := secretToken()
	name, err := q.AwaitConfirmation(ctx, db.AwaitConfirmationParams{ConfirmHash: confirmHash, StateHash: hash, InstallationID: found.ID})
	if err != nil {
		return Approval{}, ifMissing(err, errExpired)
	}
	return Approval{Confirm: &Confirmation{Token: confirm, Account: found.Account, Organization: name, Repositories: len(found.Repositories)}}, nil
}

// accounts lists those that already have the app and are not connected yet.
func (s *Service) accounts(ctx context.Context, state, token string, org pgtype.UUID) (Approval, error) {
	list, err := s.app.Installations(ctx, token)
	if err != nil {
		return Approval{}, s.unreachable(ctx, err)
	}
	connected, err := database.New(s.pool).ListInstallations(ctx, org)
	if err != nil {
		return Approval{}, err
	}
	list = slices.DeleteFunc(list, func(i githubapp.Installation) bool {
		return slices.ContainsFunc(connected, func(c db.ListInstallationsRow) bool { return c.ID == i.ID })
	})
	return Approval{Accounts: list, InstallURL: s.app.InstallURL(state)}, nil
}

// Confirm connects the account. The person can try again with the same token when GitHub
// could not be reached, because nothing was used up yet.
func (s *Service) Confirm(ctx context.Context, token string) error {
	hash := tokenHash(token)
	id, err := database.New(s.pool).FindConfirmation(ctx, hash)
	if err != nil {
		return ifMissing(err, errExpired)
	}
	found, err := s.app.Installation(ctx, id)
	if errors.Is(err, githubapp.ErrNotFound) {
		return errNothingShared
	}
	if err != nil {
		return s.unreachable(ctx, err)
	}
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		attempt, err := q.UseConfirmation(ctx, hash)
		if err != nil {
			return ifMissing(err, errExpired)
		}
		if _, err := q.LockOrgOwner(ctx, db.LockOrgOwnerParams{OrgID: attempt.OrgID, UserID: attempt.UserID}); err != nil {
			return ifMissing(err, errOwnersOnly)
		}
		if err := saveInstallation(ctx, q, found); err != nil {
			return err
		}
		return q.ConnectInstallation(ctx, db.ConnectInstallationParams{OrgID: attempt.OrgID, InstallationID: id, ConnectedBy: attempt.UserID})
	})
}
