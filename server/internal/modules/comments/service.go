// Package comments holds what a team says about its tasks.
package comments

import (
	"context"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Kind marks a comment in the team's changes.
const Kind = "comment"

const pageSize = 100

var (
	errNotAuthor    = httpapi.NewError(403, "Only the person who wrote this comment can edit it.")
	errParent       = httpapi.NewError(400, "The comment you replied to no longer exists.")
	errReplyToReply = httpapi.NewError(400, "Reply to the first comment of the thread instead.")
	errNotAThread   = httpapi.NewError(400, "Only the first comment of a thread can be resolved.")
)

// Inbox is what comments need from the inbox.
type Inbox interface {
	// CommentAdded runs in the transaction of the comment.
	CommentAdded(ctx context.Context, w changefeed.Write, task pgtype.UUID, reply bool) error
}

type Service struct {
	pool  *pgxpool.Pool
	inbox Inbox
}

func NewService(pool *pgxpool.Pool, inbox Inbox) *Service { return &Service{pool, inbox} }

// List returns one page. The next one starts after its last comment.
func (s *Service) List(ctx context.Context, team, user, task, after pgtype.UUID) (page Page, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		if err := changefeed.RequireMember(ctx, q, team, user); err != nil {
			return err
		}
		if err := requireOpenTask(ctx, q, team, task); err != nil {
			return err
		}
		if after.Valid {
			last, err := find(ctx, q, team, after)
			if err != nil {
				return err
			}
			if last.TaskID != task {
				return changefeed.ErrItemGone
			}
		}
		ids, err := q.ListTaskComments(ctx, db.ListTaskCommentsParams{TeamID: team, TaskID: task, After: after, PageSize: pageSize + 1})
		if err != nil {
			return err
		}
		page = Page{Comments: []*Comment{}, HasMore: len(ids) > pageSize}
		ids = ids[:min(len(ids), pageSize)]
		found, err := Load(ctx, q, team, ids)
		for _, id := range ids {
			if found[id] != nil {
				page.Comments = append(page.Comments, found[id])
			}
		}
		return err
	})
	return page, err
}

func requireOpenTask(ctx context.Context, q *db.Queries, team, task pgtype.UUID) error {
	open, err := q.IsOpenTask(ctx, db.IsOpenTaskParams{TeamID: team, ID: task})
	if err == nil && !open {
		return changefeed.ErrItemGone
	}
	return err
}

// Load finds comments for the team's changes. A deleted one is missing, unless it still has
// replies.
func Load(ctx context.Context, q *db.Queries, team pgtype.UUID, ids []pgtype.UUID) (map[pgtype.UUID]*Comment, error) {
	rows, err := q.GetComments(ctx, db.GetCommentsParams{TeamID: team, Ids: ids})
	comments := make(map[pgtype.UUID]*Comment, len(rows))
	for _, row := range rows {
		comments[row.ID] = &Comment{ID: row.ID, TaskID: row.TaskID, ParentID: database.UUIDOrNil(row.ParentID), AuthorID: database.UUIDOrNil(row.AuthorID),
			Body: row.Body, CreatedAt: row.CreatedAt.Time.UTC(), EditedAt: database.TimeOrNil(row.EditedAt),
			ResolvedAt: database.TimeOrNil(row.ResolvedAt), DeletedAt: database.TimeOrNil(row.DeletedAt)}
	}
	return comments, err
}

func find(ctx context.Context, q *db.Queries, team, id pgtype.UUID) (*Comment, error) {
	comments, err := Load(ctx, q, team, []pgtype.UUID{id})
	if err == nil && comments[id] == nil {
		return nil, changefeed.ErrItemGone
	}
	return comments[id], err
}

func (s *Service) Create(ctx context.Context, op changefeed.Operation, task pgtype.UUID, input New) (comment *Comment, err error) {
	if !validBody(input.Body) {
		return nil, httpapi.BadInput
	}
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil {
			return err
		}
		if !replayed {
			if err := s.insert(ctx, w, task, input); err != nil {
				return err
			}
		}
		comment, err = find(ctx, q, op.Team, op.Item)
		return err
	})
	return comment, err
}

func (s *Service) insert(ctx context.Context, w changefeed.Write, task pgtype.UUID, input New) error {
	if err := w.CheckNew(ctx); err != nil {
		return err
	}
	if err := requireOpenTask(ctx, w.Queries, w.Team, task); err != nil {
		return err
	}
	if input.ParentID != nil {
		parents, err := Load(ctx, w.Queries, w.Team, []pgtype.UUID{*input.ParentID})
		if err != nil {
			return err
		}
		parent := parents[*input.ParentID]
		if parent == nil || parent.TaskID != task {
			return errParent
		}
		if parent.ParentID != nil {
			return errReplyToReply
		}
	}
	if err := w.Queries.AddComment(ctx, db.AddCommentParams{TeamID: w.Team, ID: w.Item, TaskID: task,
		ParentID: database.UUID(input.ParentID), AuthorID: w.Actor, Body: *input.Body}); err != nil {
		return err
	}
	if err := s.inbox.CommentAdded(ctx, w, task, input.ParentID != nil); err != nil {
		return err
	}
	return w.Record(ctx)
}

// Update lets only the author change the text. Anyone on the team can resolve a thread.
func (s *Service) Update(ctx context.Context, op changefeed.Operation, edit func(*Fields) error) (comment *Comment, err error) {
	err = database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil {
			return err
		}
		if comment, err = find(ctx, q, op.Team, op.Item); err != nil || replayed {
			return err
		}
		if err := update(ctx, w, comment, edit); err != nil {
			return err
		}
		comment, err = find(ctx, q, op.Team, op.Item)
		return err
	})
	return comment, err
}

func update(ctx context.Context, w changefeed.Write, current *Comment, edit func(*Fields) error) error {
	body, resolved := current.Body, current.ResolvedAt != nil
	f := Fields{&body, &resolved}
	if err := edit(&f); err != nil {
		return err
	}
	if f.Body == nil || f.Resolved == nil {
		return httpapi.BadInput
	}
	if *f.Body != current.Body {
		if current.DeletedAt != nil {
			return changefeed.ErrItemGone
		}
		if database.UUID(current.AuthorID) != w.Actor {
			return errNotAuthor
		}
		if !validBody(f.Body) {
			return httpapi.BadInput
		}
	}
	if *f.Resolved && current.ParentID != nil {
		return errNotAThread
	}
	if err := w.Queries.UpdateComment(ctx, db.UpdateCommentParams{TeamID: w.Team, ID: w.Item, Body: *f.Body, Resolved: *f.Resolved}); err != nil {
		return err
	}
	return w.Record(ctx)
}

// Delete is for the author, and for an owner or admin on the team.
func (s *Service) Delete(ctx context.Context, op changefeed.Operation) error {
	return database.Transaction(ctx, s.pool, func(ctx context.Context, q *db.Queries) error {
		w, replayed, err := changefeed.Begin(ctx, q, op)
		if err != nil || replayed {
			return err
		}
		comment, err := find(ctx, q, op.Team, op.Item)
		if err != nil {
			return err
		}
		if comment.DeletedAt != nil {
			return changefeed.ErrItemGone
		}
		if database.UUID(comment.AuthorID) != w.Actor {
			if err := changefeed.RequireManager(ctx, q, w.Team, w.Actor); err != nil {
				return err
			}
		}
		if err := remove(ctx, w, comment); err != nil {
			return err
		}
		return w.Record(ctx)
	})
}

// remove clears the text of a comment that has replies, so the thread stays. When the last
// reply goes, a cleared comment goes with it.
func remove(ctx context.Context, w changefeed.Write, comment *Comment) error {
	replies, err := w.Queries.HasReplies(ctx, db.HasRepliesParams{TeamID: w.Team, TaskID: comment.TaskID, ID: w.Item})
	if err != nil {
		return err
	}
	if replies {
		return w.Queries.ClearComment(ctx, db.ClearCommentParams{TeamID: w.Team, ID: w.Item})
	}
	if err := w.Queries.DeleteComment(ctx, db.DeleteCommentParams{TeamID: w.Team, ID: w.Item}); err != nil || comment.ParentID == nil {
		return err
	}
	parent, err := find(ctx, w.Queries, w.Team, *comment.ParentID)
	if err != nil || parent.DeletedAt == nil {
		return err
	}
	replies, err = w.Queries.HasReplies(ctx, db.HasRepliesParams{TeamID: w.Team, TaskID: comment.TaskID, ID: parent.ID})
	if err != nil || replies {
		return err
	}
	if err := w.Queries.DeleteComment(ctx, db.DeleteCommentParams{TeamID: w.Team, ID: parent.ID}); err != nil {
		return err
	}
	_, err = changefeed.RecordItems(ctx, w.Queries, w.Team, w.Actor, Kind, []pgtype.UUID{parent.ID})
	return err
}
