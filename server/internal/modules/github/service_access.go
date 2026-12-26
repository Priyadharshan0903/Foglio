package github

import (
	"context"
	"errors"
	"slices"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/githubapp"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
)

// Show lists accounts for every member. Repository names can be private, so only
// people who can share them with a team see the list.
func (s *Service) Show(ctx context.Context, org, user pgtype.UUID) (overview Overview, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		role, err := orgRole(ctx, q, org, user)
		if err != nil {
			return err
		}
		overview, err = s.describe(ctx, q, org, role)
		return err
	})
	return overview, err
}

func (s *Service) describe(ctx context.Context, q *db.Queries, org pgtype.UUID, role string) (Overview, error) {
	overview := Overview{Accounts: []Account{}, Available: s.app != nil}
	if s.app == nil {
		return overview, nil
	}
	rows, err := q.ListInstallations(ctx, org)
	if err != nil {
		return overview, err
	}
	for _, row := range rows {
		overview.Accounts = append(overview.Accounts, Account{ID: row.ID, Name: row.Account, Suspended: row.Suspended, Repositories: []SharedRepository{},
			SettingsURL: s.app.SettingsURL(githubapp.Installation{ID: row.ID, Account: row.Account, Organization: row.Organization})})
	}
	if role == "member" || len(rows) == 0 {
		return overview, nil
	}
	repositories, err := q.ListInstallationRepositories(ctx, org)
	if err != nil {
		return overview, err
	}
	for _, row := range repositories {
		if i := slices.IndexFunc(overview.Accounts, func(a Account) bool { return a.ID == row.InstallationID }); i >= 0 {
			account := &overview.Accounts[i]
			account.Repositories = append(account.Repositories, SharedRepository{row.RepositoryID, row.Name, row.Private})
		}
	}
	return overview, nil
}

// Refresh asks GitHub again. Events do this too, but they cannot reach a development
// server and can be missed.
func (s *Service) Refresh(ctx context.Context, org, user pgtype.UUID) (overview Overview, err error) {
	var role string
	var accounts []db.ListInstallationsRow
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) (err error) {
		if role, err = orgRole(ctx, q, org, user); err != nil {
			return err
		}
		if role == "member" {
			return httpapi.Forbidden
		}
		if s.app == nil {
			return errOff
		}
		accounts, err = q.ListInstallations(ctx, org)
		return err
	})
	if err != nil {
		return overview, err
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	for _, account := range accounts {
		if err := s.update(ctx, account.ID); err != nil {
			return overview, err
		}
	}
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) (err error) {
		overview, err = s.describe(ctx, q, org, role)
		return err
	})
	return overview, err
}

// AccessChanged ignores installations that no organization uses.
func (s *Service) AccessChanged(ctx context.Context, installation int64) error {
	if s.app == nil {
		return nil
	}
	known, err := database.New(s.pool).HasInstallation(ctx, installation)
	if err != nil || !known {
		return err
	}
	return s.update(ctx, installation)
}

// update saves what GitHub shares now. It never adds an installation nobody connected.
func (s *Service) update(ctx context.Context, id int64) error {
	started := time.Now()
	found, err := s.app.Installation(ctx, id)
	gone := errors.Is(err, githubapp.ErrNotFound)
	if err != nil && !gone {
		s.logger.WarnContext(ctx, "github installation check failed", "installation", id, logging.Cause(err))
		if errors.Is(err, githubapp.ErrTooMany) {
			return errTooMany
		}
		return errUnreachable
	}
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		checked, err := q.LockInstallation(ctx, id)
		if errors.Is(err, pgx.ErrNoRows) || (err == nil && gone && checked.Time.After(started)) {
			return nil
		}
		if err != nil {
			return err
		}
		if !gone {
			return saveInstallation(ctx, q, found)
		}
		removed, err := q.RemoveInstallationRepositories(ctx, db.RemoveInstallationRepositoriesParams{InstallationID: id, Keep: []int64{}})
		if err != nil {
			return err
		}
		if err := q.DeleteInstallation(ctx, id); err != nil {
			return err
		}
		return removeAccess(ctx, q, removed, pgtype.UUID{}, pgtype.UUID{})
	})
}

func saveInstallation(ctx context.Context, q *db.Queries, i githubapp.Installation) error {
	n, err := q.SaveInstallation(ctx, db.SaveInstallationParams{ID: i.ID, Account: i.Account, Organization: i.Organization,
		Suspended: i.Suspended, CheckedAt: pgtype.Timestamptz{Time: i.CheckedAt, Valid: true}})
	if err != nil || n == 0 {
		return err
	}
	list := db.SaveInstallationRepositoriesParams{InstallationID: i.ID, Ids: []int64{}, Names: []string{}, Private: []bool{}}
	for _, r := range i.Repositories {
		list.Ids, list.Names, list.Private = append(list.Ids, r.ID), append(list.Names, r.Name), append(list.Private, r.Private)
	}
	removed, err := q.RemoveInstallationRepositories(ctx, db.RemoveInstallationRepositoriesParams{InstallationID: i.ID, Keep: list.Ids})
	if err != nil {
		return err
	}
	if err := q.SaveInstallationRepositories(ctx, list); err != nil {
		return err
	}
	return removeAccess(ctx, q, removed, pgtype.UUID{}, pgtype.UUID{})
}

// removeAccess disconnects repositories from teams, in one organization or in all of
// them. Locks go repositories first, then teams, each in order, like every other write.
func removeAccess(ctx context.Context, q *db.Queries, repositories []int64, org, actor pgtype.UUID) error {
	connections, err := q.ListConnections(ctx, db.ListConnectionsParams{Repositories: repositories, OrgID: org})
	if err != nil || len(connections) == 0 {
		return err
	}
	teams := []pgtype.UUID{}
	for i, c := range connections {
		if i == 0 || connections[i-1].RepositoryID != c.RepositoryID {
			if err := q.LockRepository(ctx, c.RepositoryID); err != nil {
				return err
			}
		}
		teams = append(teams, c.TeamID)
	}
	if _, err := q.LockTeams(ctx, teams); err != nil {
		return err
	}
	for _, c := range connections {
		if err := dropRepository(ctx, q, c.TeamID, c.RepositoryID, actor); err != nil {
			return err
		}
	}
	return nil
}

// Disconnect changes nothing when the account is not connected, so a repeated request is
// harmless.
func (s *Service) Disconnect(ctx context.Context, org, user pgtype.UUID, installation int64) error {
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		role, err := orgRole(ctx, q, org, user)
		if err != nil {
			return err
		}
		if role != "owner" {
			return errOwnersOnly
		}
		if _, err := q.LockInstallation(ctx, installation); errors.Is(err, pgx.ErrNoRows) {
			return nil
		} else if err != nil {
			return err
		}
		repositories, err := q.ListInstallationRepositories(ctx, org)
		if err != nil {
			return err
		}
		if n, err := q.DisconnectInstallation(ctx, db.DisconnectInstallationParams{OrgID: org, InstallationID: installation}); err != nil || n == 0 {
			return err
		}
		var shared []int64
		for _, row := range repositories {
			if row.InstallationID == installation {
				shared = append(shared, row.RepositoryID)
			}
		}
		if err := removeAccess(ctx, q, shared, org, user); err != nil {
			return err
		}
		return q.DeleteUnusedInstallation(ctx, installation)
	})
}
