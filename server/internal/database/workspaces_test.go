package database_test

import (
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/httpapi"
	platform "github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
	"github.com/jackc/pgx/v5/pgxpool"
)

type workspaceResponse struct {
	Organizations []struct {
		ID, Name, Role string
		Teams          []struct{ ID, Name, TicketKey string }
	}
	SelectedTeamID, Code string
	Members              []struct {
		UserID, Role, JoinedAt string
		IsCurrentUser          bool
	}
}

type sendRequest func(device, method, path, body string, status int) workspaceResponse

func workspaceClient(t *testing.T, mux http.Handler) sendRequest {
	t.Helper()
	return func(device, method, path, body string, status int) workspaceResponse {
		t.Helper()
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(method, path, strings.NewReader(body))
		req.Header.Set("Authorization", "Bearer "+strings.Repeat(device, 64))
		mux.ServeHTTP(rec, req)
		if rec.Code != status {
			t.Fatalf("%s %s returned %d, want %d: %s", method, path, rec.Code, status, rec.Body)
		}
		if status == 204 && rec.Body.Len() != 0 {
			t.Fatalf("expected no response body after edit: %s", rec.Body)
		}
		var result workspaceResponse
		if status == 200 {
			decoder := json.NewDecoder(rec.Body)
			decoder.DisallowUnknownFields()
			if err := decoder.Decode(&result); err != nil {
				t.Fatal(err)
			}
		}
		return result
	}
}

func registerLocal(mux *http.ServeMux, pool *pgxpool.Pool) {
	router := httpapi.NewLocalRouter(mux, pool, slog.Default())
	httpapi.RegisterWorkspaces(router, pool, httpapi.NewGitHub(pool, nil, slog.Default()))
}

func TestWorkspaces(t *testing.T) {
	ctx, pool := testkit.Database(t)
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	mux := platform.New(db.New(pool).CheckSchema, slog.Default())
	const orgs = "/v1/orgs"
	const redeem = "/v1/invites/accept"
	const org = `{"organizationName":"Studio","teamName":"Platform","ticketKey":"plat"}`
	const team = `{"teamName":"Design","ticketKey":"DSN"}`
	send := workspaceClient(t, mux)

	send("a", "GET", orgs, "", 404)
	registerLocal(mux, pool)
	send("", "GET", orgs, "", 401)
	send("a", "POST", orgs, `{"organizationName":"Studio","teamName":"Platform","ticketKey":"bad-key"}`, 400)
	send("a", "POST", orgs, `{"role":"owner"}`, 400)
	if len(send("a", "GET", orgs, "", 200).Organizations) != 0 {
		t.Fatal("invalid request created organization")
	}
	first := send("a", "POST", orgs, org, 200)
	o := first.Organizations[0]
	if o.Role != "owner" || o.Teams[0].TicketKey != "PLAT" || first.SelectedTeamID != o.Teams[0].ID {
		t.Fatal("owner or initial team missing")
	}
	path := orgs + "/" + o.ID + "/teams"
	invite := "/v1/teams/" + first.SelectedTeamID + "/invites"
	send("b", "POST", path, team, 403)
	send("b", "POST", invite, "", 403)
	if len(send("b", "GET", orgs, "", 200).Organizations) != 0 {
		t.Fatal("another account saw a private team")
	}
	second := send("a", "POST", path, team, 200)
	send("a", "POST", path, team, 409)
	if len(second.Organizations[0].Teams) != 2 {
		t.Fatal("missing second team")
	}
	if len(send("a", "POST", orgs, org, 200).Organizations) != 2 {
		t.Fatal("same ticket key should work across organizations")
	}
	code := func() string {
		c := send("a", "POST", invite, "", 200).Code
		if len(c) != 43 {
			t.Fatal("expected 32 random bytes")
		}
		return `{"code":"` + c + `"}`
	}
	expired := code()
	if _, err := pool.Exec(ctx, "UPDATE team_invites SET expires_at = now() - interval '1 hour'"); err != nil {
		t.Fatal(err)
	}
	send("b", "POST", redeem, expired, 400)
	valid := code()
	send("a", "POST", redeem, valid, 409)
	joined := send("b", "POST", redeem, valid, 200)
	if len(joined.Organizations) != 1 || joined.Organizations[0].Role != "member" || len(joined.Organizations[0].Teams) != 1 || joined.SelectedTeamID != first.SelectedTeamID {
		t.Fatal("joining must grant only the invited team")
	}
	send("c", "POST", redeem, valid, 400)
	send("b", "POST", invite, "", 403)
	send("b", "POST", path, team, 403)
	invite = "/v1/teams/" + second.SelectedTeamID + "/invites"
	joined = send("b", "POST", redeem, code(), 200)
	if len(joined.Organizations) != 1 || len(joined.Organizations[0].Teams) != 2 {
		t.Fatal("existing org member could not join a second team")
	}
	var grants int
	if err := pool.QueryRow(ctx, "SELECT count(*) FROM org_member_events WHERE org_id=$1 AND new_role='member'", o.ID).Scan(&grants); err != nil || grants != 1 {
		t.Fatalf("joining two teams must create one organization grant, got %d: %v", grants, err)
	}
	if _, err := pool.Exec(ctx, "DELETE FROM org_members WHERE role='member'"); err != nil {
		t.Fatal(err)
	}
	if len(send("b", "GET", orgs, "", 200).Organizations) != 0 {
		t.Fatal("revoked membership remains visible")
	}
}

func TestGeneratedTicketKeys(t *testing.T) {
	ctx, pool := testkit.Database(t)
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	mux := platform.New(db.New(pool).CheckSchema, slog.Default())
	registerLocal(mux, pool)
	send := workspaceClient(t, mux)
	key := func(r workspaceResponse) string {
		t.Helper()
		for _, o := range r.Organizations {
			for _, team := range o.Teams {
				if team.ID == r.SelectedTeamID {
					return team.TicketKey
				}
			}
		}
		t.Fatal("the new team is missing")
		return ""
	}
	first := send("a", "POST", "/v1/orgs", `{"organizationName":"Studio","teamName":"Platform"}`, 200)
	path := "/v1/orgs/" + first.Organizations[0].ID + "/teams"
	if got := key(first); got != "PLAT" {
		t.Fatalf("first team got %s", got)
	}
	send("b", "POST", path, `{"teamName":"Platform"}`, 403)
	for _, tc := range []struct{ body, want string }{
		{`{"teamName":"Platform"}`, "PLAT2"},
		{`{"teamName":"Anything","ticketKey":"plat3"}`, "PLAT3"},
		{`{"teamName":"Platypus","ticketKey":" "}`, "PLAT4"},
		{`{"teamName":"3D Art"}`, "DART"},
		{`{"teamName":"Équipe"}`, "EQUI"},
		{`{"teamName":"QA"}`, "QA"},
		{`{"teamName":"设计"}`, "TEAM"},
		{`{"teamName":"42"}`, "TEAM2"},
	} {
		if got := key(send("a", "POST", path, tc.body, 200)); got != tc.want {
			t.Errorf("%s got %s, want %s", tc.body, got, tc.want)
		}
	}
	send("a", "POST", path, `{"teamName":"Platform","ticketKey":"PLAT"}`, 409)
	send("a", "POST", path, `{"teamName":"Platform","ticketKey":"2PLAT"}`, 400)

	// Another organization starts from PLAT again.
	if got := key(send("b", "POST", "/v1/orgs", `{"organizationName":"Other","teamName":"Platform"}`, 200)); got != "PLAT" {
		t.Fatalf("another organization got %s", got)
	}

	// Teams created together, with and without a chosen key, never share or fail over one.
	var wg sync.WaitGroup
	codes := make(chan int, 20)
	for i := range 20 {
		body := `{"teamName":"Search"}`
		if i == 0 {
			body = `{"teamName":"Search","ticketKey":"SEAR9999"}`
		}
		wg.Go(func() {
			rec := httptest.NewRecorder()
			req := httptest.NewRequest("POST", path, strings.NewReader(body))
			req.Header.Set("Authorization", "Bearer "+strings.Repeat("a", 64))
			mux.ServeHTTP(rec, req)
			codes <- rec.Code
		})
	}
	wg.Wait()
	close(codes)
	for code := range codes {
		if code != 200 {
			t.Errorf("creating teams together returned %d", code)
		}
	}
	var keys int
	if err := pool.QueryRow(ctx, "SELECT count(DISTINCT ticket_key) FROM teams WHERE name = 'Search'").Scan(&keys); err != nil || keys != 20 {
		t.Fatalf("20 teams have %d keys: %v", keys, err)
	}
}

func TestOrganizationMembers(t *testing.T) {
	ctx, pool := testkit.Database(t)
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	mux := platform.New(db.New(pool).CheckSchema, slog.Default())
	registerLocal(mux, pool)
	send := workspaceClient(t, mux)
	const create = `{"organizationName":"Studio","teamName":"Platform","ticketKey":"PLAT"}`
	const promote = `{"role":"admin"}`
	const demote = `{"role":"member"}`
	first := send("a", "POST", "/v1/orgs", create, 200)
	org := first.Organizations[0].ID
	path := "/v1/orgs/" + org + "/members"
	invite := "/v1/teams/" + first.SelectedTeamID + "/invites"
	join := func(device string) {
		t.Helper()
		code := send("a", "POST", invite, "", 200).Code
		send(device, "POST", "/v1/invites/accept", `{"code":"`+code+`"}`, 200)
	}
	id := func(device, path string) string {
		t.Helper()
		members := send(device, "GET", path, "", 200).Members
		for _, m := range members {
			if m.IsCurrentUser && m.JoinedAt != "" {
				return m.UserID
			}
		}
		t.Fatal("missing current user or join time")
		return ""
	}
	owner := id("a", path)
	send("", "GET", path, "", 401)
	send("e", "GET", path, "", 403)
	send("a", "GET", "/v1/orgs/nope/members", "", 400)
	send("a", "DELETE", path+"/not-a-uuid", "", 400)
	join("b")
	join("c")
	b, c := id("b", path), id("c", path)
	other := send("d", "POST", "/v1/orgs", create, 200).Organizations[0].ID
	outsider := id("d", "/v1/orgs/"+other+"/members")
	send("d", "GET", path, "", 403)
	send("d", "PATCH", path+"/"+b, promote, 403)
	send("a", "DELETE", path+"/"+outsider, "", 404)
	send("a", "PATCH", path+"/"+owner, demote, 403)
	send("a", "DELETE", path+"/"+owner, "", 403)
	send("b", "PATCH", path+"/"+c, promote, 403)
	send("b", "DELETE", path+"/"+c, "", 403)
	for _, body := range []string{`{}`, `{"role":"owner"}`, `{"role":"ADMIN"}`, `{"role":"admin","orgId":"other"}`, promote + demote} {
		send("a", "PATCH", path+"/"+b, body, 400)
	}
	send("a", "DELETE", path+"/"+b, promote, 400)
	if _, err := pool.Exec(ctx, "ALTER TABLE org_member_events ADD CONSTRAINT reject_test_change CHECK (previous_role IS NULL)"); err != nil {
		t.Fatal(err)
	}
	send("a", "PATCH", path+"/"+b, promote, 500)
	if role := send("b", "GET", "/v1/orgs", "", 200).Organizations[0].Role; role != "member" {
		t.Fatal("a failed audit insert must roll back the role change")
	}
	if _, err := pool.Exec(ctx, "ALTER TABLE org_member_events DROP CONSTRAINT reject_test_change"); err != nil {
		t.Fatal(err)
	}
	send("a", "PATCH", path+"/"+b, promote, 204)
	send("a", "PATCH", path+"/"+b, promote, 204)
	if roles := send("b", "GET", "/v1/orgs", "", 200).Organizations; len(roles) != 1 || roles[0].Role != "admin" {
		t.Fatal("role change did not reach the current membership view")
	}
	send("b", "DELETE", path+"/"+owner, "", 403)
	send("b", "PATCH", path+"/"+c, promote, 204)
	send("b", "PATCH", path+"/"+c, demote, 403)
	send("c", "DELETE", path+"/"+b, "", 403)
	pending := send("c", "POST", invite, "", 200).Code
	send("a", "PATCH", path+"/"+c, demote, 204)
	send("e", "POST", "/v1/invites/accept", `{"code":"`+pending+`"}`, 400)
	send("c", "POST", invite, "", 403)
	send("b", "DELETE", path+"/"+c, "", 204)
	send("c", "GET", path, "", 403)
	if len(send("c", "GET", "/v1/orgs", "", 200).Organizations) != 0 {
		t.Fatal("removed member retained access")
	}
	var teamAccess bool
	if err := pool.QueryRow(ctx, "SELECT EXISTS (SELECT 1 FROM team_members WHERE org_id=$1 AND user_id=$2)", org, c).Scan(&teamAccess); err != nil || teamAccess {
		t.Fatalf("team access remained after removal: %v", err)
	}
	if len(send("b", "GET", path, "", 200).Members) != 2 {
		t.Fatal("directory did not reflect removal")
	}
	rows, err := pool.Query(ctx, `SELECT actor_id::text,user_id::text,coalesce(previous_role,''),coalesce(new_role,'')
        FROM org_member_events WHERE org_id=$1 ORDER BY id`, org)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	want := [][4]string{
		{owner, owner, "", "owner"}, {b, b, "", "member"}, {c, c, "", "member"},
		{owner, b, "member", "admin"}, {b, c, "member", "admin"}, {owner, c, "admin", "member"}, {b, c, "member", ""},
	}
	for i, event := range want {
		var got [4]string
		if !rows.Next() {
			t.Fatalf("missing event %d: %v", i, rows.Err())
		}
		if err := rows.Scan(&got[0], &got[1], &got[2], &got[3]); err != nil || got != event {
			t.Fatalf("event %d got %v, want %v: %v", i, got, event, err)
		}
	}
	if rows.Next() || rows.Err() != nil {
		t.Fatalf("unexpected event or database error: %v", rows.Err())
	}
}
