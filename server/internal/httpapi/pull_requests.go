package httpapi

import (
	"context"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/Priyadharshan0903/Foglio/server/internal/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/tasks"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/jackc/pgx/v5/pgtype"
)

const maxTicketRefs = 50

var (
	ticketRef       = regexp.MustCompile(`[A-Za-z][A-Za-z0-9]{0,11}-[1-9][0-9]{0,17}`)
	pullRequestPath = regexp.MustCompile(`^/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/([1-9][0-9]{0,17})(/.*)?$`)
)

type repository struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
}

// ticketRefs finds complete ticket IDs. PLAT-420 and XPLAT-42 are different tickets
// from PLAT-42, so a match must not touch another letter or digit.
func ticketRefs(texts ...string) []string {
	refs := []string{}
	for _, s := range texts {
		for _, at := range ticketRef.FindAllStringIndex(s, -1) {
			before, _ := utf8.DecodeLastRuneInString(s[:at[0]])
			after, _ := utf8.DecodeRuneInString(s[at[1]:])
			ref := strings.ToUpper(s[at[0]:at[1]])
			if wordRune(before) || wordRune(after) || slices.Contains(refs, ref) {
				continue
			}
			if refs = append(refs, ref); len(refs) == maxTicketRefs {
				return refs
			}
		}
	}
	return refs
}

func wordRune(r rune) bool { return unicode.IsLetter(r) || unicode.IsDigit(r) }

// syncPullRequest updates links in every connected team and adds a change for each
// task whose card now looks different. The caller holds the repository lock.
func syncPullRequest(ctx context.Context, q *db.Queries, repositoryID, number int64, changed bool) error {
	teams, err := q.LockConnectedTeams(ctx, repositoryID)
	if err != nil {
		return err
	}
	repository, only := pgtype.Int8{Int64: repositoryID, Valid: true}, pgtype.Int8{Int64: number, Valid: true}
	for _, teamID := range teams {
		affected, err := q.RemoveStaleLinks(ctx, db.RemoveStaleLinksParams{TeamID: teamID, RepositoryID: repositoryID, Number: number})
		if err != nil {
			return err
		}
		added, err := q.AddAutomaticLinks(ctx, db.AddAutomaticLinksParams{TeamID: teamID, RepositoryID: repository, Number: only})
		if err != nil {
			return err
		}
		affected = append(affected, added...)
		if changed {
			linked, err := q.ListLinkedTasks(ctx, db.ListLinkedTasksParams{TeamID: teamID, RepositoryID: repositoryID, Number: only})
			if err != nil {
				return err
			}
			affected = append(affected, linked...)
		}
		if err := tasks.RecordChanges(ctx, q, teamID, pgtype.UUID{}, affected); err != nil {
			return err
		}
	}
	return nil
}

// PullRequests gives the tasks module what it needs from GitHub.
type PullRequests struct{}

func (PullRequests) LinkNewTask(ctx context.Context, q *db.Queries, team, task pgtype.UUID) error {
	_, err := q.AddAutomaticLinks(ctx, db.AddAutomaticLinksParams{TeamID: team, TaskID: task})
	return err
}

func (PullRequests) ForTasks(ctx context.Context, q *db.Queries, team pgtype.UUID, ids []pgtype.UUID) (map[pgtype.UUID][]tasks.PullRequest, error) {
	rows, err := q.ListTaskPullRequests(ctx, db.ListTaskPullRequestsParams{TeamID: team, Ids: ids})
	if err != nil {
		return nil, err
	}
	linked := map[pgtype.UUID][]tasks.PullRequest{}
	for _, row := range rows {
		linked[row.TaskID] = append(linked[row.TaskID], tasks.PullRequest{RepositoryID: row.RepositoryID, Repository: row.Repository,
			Number: row.Number, Title: row.Title, URL: row.Url, State: row.State, Review: row.Review, Manual: row.Manual})
	}
	return linked, nil
}

// parsePullRequestURL accepts only github.com, including its Files and Commits tabs.
func parsePullRequestURL(raw string) (name string, number int64, ok bool) {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || u.Scheme != "https" || !strings.EqualFold(u.Host, "github.com") || u.User != nil {
		return "", 0, false
	}
	match := pullRequestPath.FindStringSubmatch(u.Path)
	if match == nil {
		return "", 0, false
	}
	number, err = strconv.ParseInt(match[2], 10, 64)
	return match[1], number, err == nil
}

// links are the routes that connect a pull request to a task by hand.
type links struct{ tasks *tasks.Service }

func (l links) add(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	var teamID, taskID pgtype.UUID
	var input struct {
		URL string `json:"url"`
	}
	if teamID.Scan(r.PathValue("team")) != nil || taskID.Scan(r.PathValue("task")) != nil || !read(r, &input) {
		return nil, badInput
	}
	name, number, ok := parsePullRequestURL(input.URL)
	if !ok {
		return nil, newError(400, "Paste a link to a pull request on github.com.")
	}
	ctx := r.Context()
	if err := changefeed.RequireMember(ctx, q, teamID, actor); err != nil {
		return nil, err
	}
	found, err := q.FindPullRequest(ctx, db.FindPullRequestParams{TeamID: teamID, Repository: name, Number: number})
	if err != nil {
		return nil, orNotFound(err, newError(404, "Foglio has no such pull request in this team’s repositories."))
	}
	if err := q.LockRepository(ctx, found.RepositoryID); err != nil {
		return nil, err
	}
	w, replayed, err := beginTaskWrite(r, q, actor, taskID)
	if err != nil {
		return nil, err
	}
	current, err := l.tasks.Find(ctx, q, teamID, taskID)
	if err != nil || replayed {
		return current, err
	}
	err = q.LinkPullRequest(ctx, db.LinkPullRequestParams{TeamID: teamID, TaskID: taskID,
		RepositoryID: found.RepositoryID, Number: found.Number, ChangedBy: actor})
	if database.IsInvalidReference(err) {
		return nil, badInput
	}
	if err != nil {
		return nil, err
	}
	if err := w.Record(ctx); err != nil {
		return nil, err
	}
	return l.tasks.Find(ctx, q, teamID, taskID)
}

func (l links) remove(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	var taskID pgtype.UUID
	repositoryID, repoErr := strconv.ParseInt(r.PathValue("repository"), 10, 64)
	number, numberErr := strconv.ParseInt(r.PathValue("number"), 10, 64)
	if taskID.Scan(r.PathValue("task")) != nil || repoErr != nil || numberErr != nil || r.ContentLength != 0 {
		return nil, badInput
	}
	w, replayed, err := beginTaskWrite(r, q, actor, taskID)
	if err != nil || replayed {
		return nil, err
	}
	n, err := q.UnlinkPullRequest(r.Context(), db.UnlinkPullRequestParams{ActorID: actor, TeamID: w.Team, TaskID: taskID,
		RepositoryID: repositoryID, Number: number})
	if err != nil {
		return nil, err
	}
	if n == 0 {
		return nil, itemGone
	}
	return nil, w.Record(r.Context())
}

func beginTaskWrite(r *http.Request, q *db.Queries, actor, taskID pgtype.UUID) (changefeed.Write, bool, error) {
	op, err := changefeed.FromRequest(r, actor, tasks.Kind, taskID)
	if err != nil {
		return changefeed.Write{}, false, err
	}
	return changefeed.Begin(r.Context(), q, op)
}

func requireManager(ctx context.Context, q *db.Queries, teamID, actor pgtype.UUID) error {
	manager, err := q.IsTeamManager(ctx, db.IsTeamManagerParams{TeamID: teamID, UserID: actor})
	if err == nil && !manager {
		return forbidden
	}
	return err
}

func listRepositories(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	var teamID pgtype.UUID
	if teamID.Scan(r.PathValue("team")) != nil {
		return nil, badInput
	}
	if err := changefeed.RequireMember(r.Context(), q, teamID, actor); err != nil {
		return nil, err
	}
	return teamRepositories(r.Context(), q, teamID)
}

func teamRepositories(ctx context.Context, q *db.Queries, teamID pgtype.UUID) (any, error) {
	rows, err := q.ListTeamRepositories(ctx, teamID)
	if err != nil {
		return nil, err
	}
	list := make([]repository, 0, len(rows))
	for _, row := range rows {
		list = append(list, repository{row.RepositoryID, row.Repository})
	}
	return map[string][]repository{"repositories": list}, nil
}

// connectRepository only accepts what GitHub shares with the team's organization now.
func (g *GitHub) connectRepository(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	var teamID pgtype.UUID
	id, err := strconv.ParseInt(r.PathValue("repository"), 10, 64)
	if teamID.Scan(r.PathValue("team")) != nil || err != nil || r.ContentLength != 0 {
		return nil, badInput
	}
	ctx := r.Context()
	if err := requireManager(ctx, q, teamID, actor); err != nil {
		return nil, err
	}
	shared, err := q.LockSharedRepository(ctx, db.LockSharedRepositoryParams{TeamID: teamID, RepositoryID: id})
	if err != nil {
		return nil, orNotFound(err, notShared)
	}
	if err := q.LockRepository(ctx, id); err != nil {
		return nil, err
	}
	if _, err := q.LockTeam(ctx, db.LockTeamParams{TeamID: teamID, UserID: actor}); err != nil {
		return nil, orNotFound(err, noTeamAccess)
	}
	added, err := q.ConnectRepository(ctx, db.ConnectRepositoryParams{TeamID: teamID, RepositoryID: id, ConnectedBy: actor})
	if err != nil {
		return nil, err
	}
	if added == 1 {
		affected, err := q.AddAutomaticLinks(ctx, db.AddAutomaticLinksParams{TeamID: teamID, RepositoryID: pgtype.Int8{Int64: id, Valid: true}})
		if err != nil {
			return nil, err
		}
		if err := tasks.RecordChanges(ctx, q, teamID, actor, affected); err != nil {
			return nil, err
		}
	}
	list, err := teamRepositories(ctx, q, teamID)
	if err != nil || g.app == nil {
		return list, err
	}
	return afterCommit(func(ctx context.Context) (any, error) {
		if added == 1 {
			if err := db.New(g.pool).CheckRepositoryFully(ctx, id); err != nil {
				g.logger.WarnContext(ctx, "github full check could not be requested", "repository", id, logging.Cause(err))
			}
		}
		if _, err := g.importPullRequests(ctx, shared.InstallationID, id, shared.Name, []string{shared.TicketKey}, nil, time.Time{}, importReviews); err != nil {
			// The repository is connected either way, and CatchUp tries again.
			g.logger.WarnContext(ctx, "github import failed", "repository", id, logging.Cause(err))
		}
		return list, nil
	}), nil
}

func disconnectRepository(r *http.Request, q *db.Queries, actor pgtype.UUID) (any, error) {
	var teamID pgtype.UUID
	id, err := strconv.ParseInt(r.PathValue("repository"), 10, 64)
	if teamID.Scan(r.PathValue("team")) != nil || err != nil || r.ContentLength != 0 {
		return nil, badInput
	}
	ctx := r.Context()
	if err := requireManager(ctx, q, teamID, actor); err != nil {
		return nil, err
	}
	if _, err := q.LockTeam(ctx, db.LockTeamParams{TeamID: teamID, UserID: actor}); err != nil {
		return nil, orNotFound(err, noTeamAccess)
	}
	return nil, dropRepository(ctx, q, teamID, id, actor)
}

func dropRepository(ctx context.Context, q *db.Queries, teamID pgtype.UUID, id int64, actor pgtype.UUID) error {
	affected, err := q.ListLinkedTasks(ctx, db.ListLinkedTasksParams{TeamID: teamID, RepositoryID: id})
	if err != nil {
		return err
	}
	if err := q.DisconnectRepository(ctx, db.DisconnectRepositoryParams{TeamID: teamID, RepositoryID: id}); err != nil {
		return err
	}
	return tasks.RecordChanges(ctx, q, teamID, actor, affected)
}
