package database_test

import (
	"encoding/json"
	"log/slog"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/database/db"
	"github.com/Priyadharshan0903/Foglio/server/internal/httpapi"
)

func TestWorkspaces(t *testing.T) {
	ctx, pool := testDatabase(t)
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	mux := httpapi.New(db.New(pool).CheckSchema, slog.Default())
	const orgs = "/v1/orgs"
	const redeem = "/v1/invites/accept"
	const org = `{"organizationName":"Studio","teamName":"Platform","ticketKey":"plat"}`
	const team = `{"teamName":"Design","ticketKey":"DSN"}`
	type response struct {
		Organizations []struct {
			ID, Name, Role string
			Teams          []struct{ ID, Name, TicketKey string }
		}
		SelectedTeamID, Code string
	}
	send := func(device, method, path, body string, status int) response {
		t.Helper()
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(method, path, strings.NewReader(body))
		req.Header.Set("Authorization", "Bearer "+strings.Repeat(device, 64))
		mux.ServeHTTP(rec, req)
		if rec.Code != status {
			t.Fatalf("%s %s returned %d, want %d: %s", method, path, rec.Code, status, rec.Body)
		}
		var result response
		if status == 200 {
			if err := json.Unmarshal(rec.Body.Bytes(), &result); err != nil {
				t.Fatal(err)
			}
		}
		return result
	}

	send("a", "GET", orgs, "", 404)
	httpapi.RegisterLocalWorkspaces(mux, pool, slog.Default())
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
