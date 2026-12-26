package httpapi

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"regexp"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/Priyadharshan0903/Foglio/server/internal/signin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/text/unicode/norm"
)

type organization struct {
	ID    pgtype.UUID `json:"id"`
	Name  string      `json:"name"`
	Role  string      `json:"role"`
	Teams []team      `json:"teams"`
}
type team struct {
	ID        pgtype.UUID `json:"id"`
	Name      string      `json:"name"`
	TicketKey string      `json:"ticketKey"`
}

type memberships struct {
	Organizations  []organization `json:"organizations"`
	SelectedTeamID *pgtype.UUID   `json:"selectedTeamId,omitempty"`
}

type apiError struct {
	status  int
	Message string `json:"message"`
}

func (e *apiError) Error() string { return e.Message }

// SafeText lets the log show the message, which never holds anything private.
func (e *apiError) SafeText() string { return e.Message }

var (
	unexpected    = &apiError{500, "Foglio could not complete this request. Refresh and try again."}
	forbidden     = &apiError{403, "You don’t have permission to manage this workspace."}
	invalidInvite = &apiError{400, "This invite code is invalid, expired or already used."}
	badInput      = &apiError{400, "Check the fields and try again."}
	ticketKey     = regexp.MustCompile(`^[A-Z][A-Z0-9]{0,11}$`)
)

type operation func(*http.Request, *db.Queries, pgtype.UUID) (any, error)

// afterCommit is an operation's answer when it still has to call GitHub, which must
// not happen while the transaction holds locks.
type afterCommit func(context.Context) (any, error)

// RegisterLocalWorkspaces is only for the loopback development stack. A random
// installation secret stands in for sign-in.
func RegisterLocalWorkspaces(mux *http.ServeMux, pool *pgxpool.Pool, github *GitHub, logger *slog.Logger) {
	registerWorkspaces(mux, pool, github, localDevice, logger)
}

// RegisterWorkspaces serves the team routes to people who signed in. It refuses device keys.
func RegisterWorkspaces(mux *http.ServeMux, pool *pgxpool.Pool, github *GitHub, people *signin.Verifier, logger *slog.Logger) {
	registerWorkspaces(mux, pool, github, people.Check, logger)
}

// Never accept a client-supplied user ID. Each body is read before the transaction
// starts, so a slow upload holds no locks.
func registerWorkspaces(mux *http.ServeMux, pool *pgxpool.Pool, github *GitHub, who authenticate, logger *slog.Logger) {
	handleUpTo := func(maxBody int64, route string, op operation) {
		mux.HandleFunc(route, func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Cache-Control", "no-store")
			w.Header().Set("Content-Type", "application/json")
			token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
			if !ok {
				token = ""
			}
			person, err := who(r.Context(), token)
			if err != nil {
				writeError(r.Context(), w, err, logger)
				return
			}
			body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
			if err != nil {
				writeError(r.Context(), w, badInput, logger)
				return
			}
			r.Body = io.NopCloser(bytes.NewReader(body))
			ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
			defer cancel()
			var response any
			err = pgx.BeginFunc(ctx, pool, func(tx pgx.Tx) error {
				q := db.New(tx)
				user, err := findUser(ctx, q, person, route)
				if errors.Is(err, pgx.ErrNoRows) {
					if route == "GET /v1/orgs" {
						response = memberships{Organizations: []organization{}}
						return nil
					}
					return forbidden
				}
				if err != nil {
					return err
				}
				response, err = op(r.WithContext(ctx), q, user)
				return err
			})
			if next, ok := response.(afterCommit); ok && err == nil {
				ctx, cancel := context.WithTimeout(r.Context(), githubTimeout)
				defer cancel()
				response, err = next(ctx)
			}
			if err != nil {
				writeError(r.Context(), w, err, logger)
				return
			}
			if response == nil {
				w.WriteHeader(http.StatusNoContent)
				return
			}
			json.NewEncoder(w).Encode(response)
		})
	}
	handle := func(route string, op operation) { handleUpTo(4096, route, op) }
	handle("GET /v1/me", showProfile)
	handle("GET /v1/orgs", func(r *http.Request, q *db.Queries, user pgtype.UUID) (any, error) {
		return list(r.Context(), q, user, nil)
	})
	handle("POST /v1/orgs", create)
	handle("POST /v1/orgs/{org}/teams", create)
	handle("GET /v1/orgs/{org}/members", listMembers)
	handle("PATCH /v1/orgs/{org}/members/{user}", editMember)
	handle("DELETE /v1/orgs/{org}/members/{user}", editMember)
	handle("GET /v1/orgs/{org}/github", github.show)
	handle("POST /v1/orgs/{org}/github/connect", github.start)
	handle("POST /v1/orgs/{org}/github/refresh", github.refresh)
	handle("DELETE /v1/orgs/{org}/github/{installation}", github.disconnect)
	handle("POST /v1/teams/{team}/invites", invite)
	handle("POST /v1/invites/accept", accept)
	handle("GET /v1/teams/{team}/statuses", listStatuses)
	handle("GET /v1/teams/{team}/changes", listChanges)
	handleUpTo(maxContentBody, "POST /v1/teams/{team}/tasks", createTask)
	handleUpTo(maxContentBody, "PATCH /v1/teams/{team}/tasks/{task}", updateTask)
	handle("DELETE /v1/teams/{team}/tasks/{task}", deleteTask)
	handle("POST /v1/teams/{team}/tasks/{task}/pull-requests", linkPullRequest)
	handle("DELETE /v1/teams/{team}/tasks/{task}/pull-requests/{repository}/{number}", unlinkPullRequest)
	handle("GET /v1/teams/{team}/repositories", listRepositories)
	handle("PUT /v1/teams/{team}/repositories/{repository}", github.connectRepository)
	handle("DELETE /v1/teams/{team}/repositories/{repository}", disconnectRepository)
	handleUpTo(maxContentBody, "POST /v1/teams/{team}/notes", createNote)
	handleUpTo(maxContentBody, "PATCH /v1/teams/{team}/notes/{note}", updateNote)
	handle("DELETE /v1/teams/{team}/notes/{note}", deleteNote)
}

// writeError answers with the problem. Only an unexpected one is logged, with its cause.
func writeError(ctx context.Context, w http.ResponseWriter, err error, logger *slog.Logger) {
	var problem *apiError
	if errors.Is(err, signin.ErrInvalid) {
		logger.InfoContext(ctx, "sign-in refused", "reason", err)
		problem = &apiError{401, "Your session has ended. Sign in again."}
	} else if errors.Is(err, signin.ErrUnavailable) {
		logger.WarnContext(ctx, "sign-in could not be checked", "reason", err)
		problem = &apiError{503, "Foglio can’t check your sign-in right now. Try again soon."}
	} else if !errors.As(err, &problem) {
		if errors.Is(ctx.Err(), context.Canceled) {
			logger.InfoContext(ctx, "the client left before the answer", logging.Cause(err))
		} else {
			logger.ErrorContext(ctx, "request failed", logging.Cause(err))
		}
		problem = unexpected
	}
	writeProblem(w, problem)
}

func writeProblem(w http.ResponseWriter, problem *apiError) {
	w.WriteHeader(problem.status)
	json.NewEncoder(w).Encode(problem)
}

func list(ctx context.Context, q *db.Queries, user pgtype.UUID, selected *pgtype.UUID) (memberships, error) {
	result := memberships{Organizations: []organization{}, SelectedTeamID: selected}
	orgs, err := q.ListOrganizations(ctx, user)
	if err != nil {
		return result, err
	}
	teams, err := q.ListTeamsForUser(ctx, user)
	if err != nil {
		return result, err
	}
	byOrg := make(map[pgtype.UUID][]team)
	for _, t := range teams {
		byOrg[t.OrgID] = append(byOrg[t.OrgID], team{t.ID, t.Name, t.TicketKey})
	}
	for _, o := range orgs {
		result.Organizations = append(result.Organizations, organization{o.ID, o.Name, o.Role, append([]team{}, byOrg[o.ID]...)})
	}
	return result, nil
}

func read(r *http.Request, dest any) bool {
	d := json.NewDecoder(r.Body)
	d.DisallowUnknownFields()
	return d.Decode(dest) == nil && d.Decode(new(any)) == io.EOF
}

func validName(s string) bool {
	return s != "" && utf8.RuneCountInString(s) <= 120 && strings.IndexFunc(s, unicode.IsControl) == -1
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

func create(r *http.Request, q *db.Queries, user pgtype.UUID) (any, error) {
	var input struct {
		OrganizationName string `json:"organizationName"`
		TeamName         string `json:"teamName"`
		TicketKey        string `json:"ticketKey"`
	}
	if !read(r, &input) {
		return nil, badInput
	}
	input.OrganizationName = strings.TrimSpace(input.OrganizationName)
	input.TeamName = strings.TrimSpace(input.TeamName)
	input.TicketKey = strings.ToUpper(strings.TrimSpace(input.TicketKey))
	if !validName(input.TeamName) || (input.TicketKey != "" && !ticketKey.MatchString(input.TicketKey)) {
		return nil, badInput
	}
	ctx := r.Context()
	var org pgtype.UUID
	if raw := r.PathValue("org"); raw != "" {
		if org.Scan(raw) != nil || input.OrganizationName != "" {
			return nil, badInput
		}
	} else {
		if !validName(input.OrganizationName) {
			return nil, badInput
		}
		var err error
		org, err = q.CreateOrganization(ctx, input.OrganizationName)
		if err != nil {
			return nil, err
		}
		if err = q.AddOrganizationOwner(ctx, db.AddOrganizationOwnerParams{OrgID: org, UserID: user}); err != nil {
			return nil, err
		}
	}
	if err := q.LockTicketKeys(ctx, org); err != nil {
		return nil, err
	}
	if input.TicketKey == "" {
		var err error
		input.TicketKey, err = q.FreeTicketKey(ctx, db.FreeTicketKeyParams{Base: baseTicketKey(input.TeamName), OrgID: org})
		if err != nil {
			return nil, err
		}
	}
	id, err := q.CreateTeam(ctx, db.CreateTeamParams{Name: input.TeamName, TicketKey: input.TicketKey, OrgID: org, UserID: user})
	var pgErr *pgconn.PgError
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, forbidden
	}
	if errors.As(err, &pgErr) && pgErr.Code == "23505" {
		return nil, &apiError{409, "That ticket key is already in use in this organization."}
	}
	if err != nil {
		return nil, err
	}
	return join(ctx, q, user, org, id)
}

func invite(r *http.Request, q *db.Queries, user pgtype.UUID) (any, error) {
	var id pgtype.UUID
	if id.Scan(r.PathValue("team")) != nil {
		return nil, badInput
	}
	var secret [32]byte
	rand.Read(secret[:])
	hash := sha256.Sum256(secret[:])
	n, err := q.CreateInvite(r.Context(), db.CreateInviteParams{TokenHash: hash[:], TeamID: id, UserID: user})
	if err != nil {
		return nil, err
	}
	if n == 0 {
		return nil, forbidden
	}
	return map[string]string{"code": base64.RawURLEncoding.EncodeToString(secret[:])}, nil
}

func accept(r *http.Request, q *db.Queries, user pgtype.UUID) (any, error) {
	var input struct {
		Code string `json:"code"`
	}
	if !read(r, &input) {
		return nil, badInput
	}
	secret, err := base64.RawURLEncoding.Strict().DecodeString(strings.TrimSpace(input.Code))
	if err != nil || len(secret) != 32 {
		return nil, invalidInvite
	}
	hash := sha256.Sum256(secret)
	ctx := r.Context()
	inv, err := q.RedeemInvite(ctx, hash[:])
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, invalidInvite
	}
	if err != nil {
		return nil, err
	}
	if err = q.JoinOrganization(ctx, db.JoinOrganizationParams{OrgID: inv.OrgID, UserID: user}); err != nil {
		return nil, err
	}
	return join(ctx, q, user, inv.OrgID, inv.TeamID)
}

func join(ctx context.Context, q *db.Queries, user, org, id pgtype.UUID) (any, error) {
	n, err := q.JoinTeam(ctx, db.JoinTeamParams{OrgID: org, TeamID: id, UserID: user})
	if err != nil {
		return nil, err
	}
	if n == 0 {
		return nil, &apiError{409, "You’re already on this team. Choose it in the sidebar."}
	}
	return list(ctx, q, user, &id)
}
