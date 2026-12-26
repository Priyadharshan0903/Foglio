package github

import (
	"context"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/Priyadharshan0903/Foglio/server/internal/modules/tasks"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
)

const maxTicketRefs = 50

var (
	errNotPullRequest     = httpapi.NewError(400, "Paste a link to a pull request on github.com.")
	errUnknownPullRequest = httpapi.NewError(404, "Foglio has no such pull request in this team’s repositories.")

	ticketRef       = regexp.MustCompile(`[A-Za-z][A-Za-z0-9]{0,11}-[1-9][0-9]{0,17}`)
	pullRequestPath = regexp.MustCompile(`^/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/([1-9][0-9]{0,17})(/.*)?$`)
)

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

// Link connects a pull request to a task by hand. The repository is locked before the team,
// like in every other write.
func (s *Service) Link(ctx context.Context, op changefeed.Operation, address string) (task *tasks.Task, err error) {
	name, number, ok := parsePullRequestURL(address)
	if !ok {
		return nil, errNotPullRequest
	}
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		if err := changefeed.RequireMember(ctx, q, op.Team, op.Actor); err != nil {
			return err
		}
		found, err := q.FindPullRequest(ctx, db.FindPullRequestParams{TeamID: op.Team, Repository: name, Number: number})
		if err != nil {
			return ifMissing(err, errUnknownPullRequest)
		}
		if err := q.LockRepository(ctx, found.RepositoryID); err != nil {
			return err
		}
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil {
			return err
		}
		task, err = s.tasks.Find(ctx, q, op.Team, op.Item)
		if err != nil || replayed {
			return err
		}
		err = q.LinkPullRequest(ctx, db.LinkPullRequestParams{TeamID: op.Team, TaskID: op.Item,
			RepositoryID: found.RepositoryID, Number: found.Number, ChangedBy: op.Actor})
		if database.IsInvalidReference(err) {
			return httpapi.BadInput
		}
		if err != nil {
			return err
		}
		if err := w.Record(ctx); err != nil {
			return err
		}
		task, err = s.tasks.Find(ctx, q, op.Team, op.Item)
		return err
	})
	return task, err
}

func (s *Service) Unlink(ctx context.Context, op changefeed.Operation, repository, number int64) error {
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil || replayed {
			return err
		}
		n, err := q.UnlinkPullRequest(ctx, db.UnlinkPullRequestParams{ActorID: op.Actor, TeamID: op.Team, TaskID: op.Item,
			RepositoryID: repository, Number: number})
		if err != nil {
			return err
		}
		if n == 0 {
			return changefeed.ErrItemGone
		}
		return w.Record(ctx)
	})
}
