// Package orgs holds people, their organizations and teams, and who may do what in them.
package orgs

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"strings"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/signin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/text/unicode/norm"
)

var (
	errInvite       = httpapi.NewError(400, "This invite code is invalid, expired or already used.")
	errKeyInUse     = httpapi.NewError(409, "That ticket key is already in use in this organization.")
	errAlreadyAdded = httpapi.NewError(409, "You’re already on this team. Choose it in the sidebar.")
)

type Service struct{ pool *pgxpool.Pool }

func NewService(pool *pgxpool.Pool) *Service { return &Service{pool} }

// List is empty for someone Foglio has not saved yet.
func (s *Service) List(ctx context.Context, person signin.Person) (result Memberships, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		user, err := findUser(ctx, q, person)
		if errors.Is(err, pgx.ErrNoRows) {
			result = Memberships{Organizations: []Organization{}}
			return nil
		}
		if err != nil {
			return err
		}
		result, err = list(ctx, q, user, nil)
		return err
	})
	return result, err
}

func list(ctx context.Context, q *db.Queries, user pgtype.UUID, selected *pgtype.UUID) (Memberships, error) {
	result := Memberships{Organizations: []Organization{}, SelectedTeamID: selected}
	orgs, err := q.ListOrganizations(ctx, user)
	if err != nil {
		return result, err
	}
	teams, err := q.ListTeamsForUser(ctx, user)
	if err != nil {
		return result, err
	}
	byOrg := make(map[pgtype.UUID][]Team)
	for _, t := range teams {
		byOrg[t.OrgID] = append(byOrg[t.OrgID], Team{t.ID, t.Name, t.TicketKey})
	}
	for _, o := range orgs {
		result.Organizations = append(result.Organizations, Organization{o.ID, o.Name, o.Role, append([]Team{}, byOrg[o.ID]...)})
	}
	return result, nil
}

// CreateOrganization makes the person its owner and starts it with one team. It saves a new
// person in the same transaction, so a refused request leaves nothing behind.
func (s *Service) CreateOrganization(ctx context.Context, person signin.Person, name string, team NewTeam) (result Memberships, err error) {
	name = strings.TrimSpace(name)
	if !team.clean() || !validName(name) {
		return result, httpapi.BadInput
	}
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		user, err := saveUser(ctx, q, person)
		if err != nil {
			return err
		}
		org, err := q.CreateOrganization(ctx, name)
		if err != nil {
			return err
		}
		if err := q.AddOrganizationOwner(ctx, db.AddOrganizationOwnerParams{OrgID: org, UserID: user}); err != nil {
			return err
		}
		result, err = addTeam(ctx, q, user, org, team)
		return err
	})
	return result, err
}

func (s *Service) CreateTeam(ctx context.Context, user, org pgtype.UUID, team NewTeam) (result Memberships, err error) {
	if !team.clean() {
		return result, httpapi.BadInput
	}
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) (err error) {
		result, err = addTeam(ctx, q, user, org, team)
		return err
	})
	return result, err
}

// addTeam relies on the query to refuse anyone who is not an owner or admin.
func addTeam(ctx context.Context, q *db.Queries, user, org pgtype.UUID, team NewTeam) (Memberships, error) {
	if err := q.LockTicketKeys(ctx, org); err != nil {
		return Memberships{}, err
	}
	if team.TicketKey == "" {
		var err error
		team.TicketKey, err = q.FreeTicketKey(ctx, db.FreeTicketKeyParams{Base: baseTicketKey(team.Name), OrgID: org})
		if err != nil {
			return Memberships{}, err
		}
	}
	id, err := q.CreateTeam(ctx, db.CreateTeamParams{Name: team.Name, TicketKey: team.TicketKey, OrgID: org, UserID: user})
	var failed *pgconn.PgError
	if errors.Is(err, pgx.ErrNoRows) {
		return Memberships{}, httpapi.Forbidden
	}
	if errors.As(err, &failed) && failed.Code == "23505" {
		return Memberships{}, errKeyInUse
	}
	if err != nil {
		return Memberships{}, err
	}
	return join(ctx, q, user, org, id)
}

// baseTicketKey takes the first four letters of a team name. Accents are dropped, and a
// name with no Latin letters gives TEAM.
func baseTicketKey(name string) string {
	key := ""
	for _, r := range norm.NFD.String(strings.ToUpper(name)) {
		if r >= 'A' && r <= 'Z' && len(key) < 4 {
			key += string(r)
		}
	}
	if key == "" {
		return "TEAM"
	}
	return key
}

func (s *Service) RenameOrganization(ctx context.Context, org, user pgtype.UUID, name string) (Memberships, error) {
	return s.rename(ctx, user, name, func(ctx context.Context, q *db.Queries, name string) (int64, error) {
		return q.RenameOrganization(ctx, db.RenameOrganizationParams{Name: name, OrgID: org, UserID: user})
	})
}

func (s *Service) RenameTeam(ctx context.Context, team, user pgtype.UUID, name string) (Memberships, error) {
	return s.rename(ctx, user, name, func(ctx context.Context, q *db.Queries, name string) (int64, error) {
		return q.RenameTeam(ctx, db.RenameTeamParams{Name: name, TeamID: team, UserID: user})
	})
}

// rename relies on the query to refuse anyone who may not rename. It answers with the
// caller's memberships, which carry the new name.
func (s *Service) rename(ctx context.Context, user pgtype.UUID, name string, change func(ctx context.Context, q *db.Queries, name string) (int64, error)) (result Memberships, err error) {
	name = strings.TrimSpace(name)
	if !validName(name) {
		return result, httpapi.BadInput
	}
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		renamed, err := change(ctx, q, name)
		if err != nil {
			return err
		}
		if renamed == 0 {
			return httpapi.Forbidden
		}
		result, err = list(ctx, q, user, nil)
		return err
	})
	return result, err
}

// Invite returns a code that works once. Only its hash is stored.
func (s *Service) Invite(ctx context.Context, team, user pgtype.UUID) (code string, err error) {
	var secret [32]byte
	rand.Read(secret[:])
	hash := sha256.Sum256(secret[:])
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		added, err := q.CreateInvite(ctx, db.CreateInviteParams{TokenHash: hash[:], TeamID: team, UserID: user})
		if err == nil && added == 0 {
			return httpapi.Forbidden
		}
		return err
	})
	return base64.RawURLEncoding.EncodeToString(secret[:]), err
}

// Accept saves a new person only when the code is good.
func (s *Service) Accept(ctx context.Context, person signin.Person, code string) (result Memberships, err error) {
	secret, err := base64.RawURLEncoding.Strict().DecodeString(strings.TrimSpace(code))
	if err != nil || len(secret) != 32 {
		return result, errInvite
	}
	hash := sha256.Sum256(secret)
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		user, err := saveUser(ctx, q, person)
		if err != nil {
			return err
		}
		invite, err := q.RedeemInvite(ctx, hash[:])
		if errors.Is(err, pgx.ErrNoRows) {
			return errInvite
		}
		if err != nil {
			return err
		}
		if err := q.JoinOrganization(ctx, db.JoinOrganizationParams{OrgID: invite.OrgID, UserID: user}); err != nil {
			return err
		}
		result, err = join(ctx, q, user, invite.OrgID, invite.TeamID)
		return err
	})
	return result, err
}

func join(ctx context.Context, q *db.Queries, user, org, team pgtype.UUID) (Memberships, error) {
	added, err := q.JoinTeam(ctx, db.JoinTeamParams{OrgID: org, TeamID: team, UserID: user})
	if err != nil {
		return Memberships{}, err
	}
	if added == 0 {
		return Memberships{}, errAlreadyAdded
	}
	return list(ctx, q, user, &team)
}
