package orgs_test

import (
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

const (
	makeOwner  = `{"role":"owner"}`
	makeAdmin  = `{"role":"admin"}`
	makeMember = `{"role":"member"}`
)

// join adds the person behind a device to the organization of a team, and returns their ID.
func join(t *testing.T, s *testkit.Team, device, org, team string) string {
	t.Helper()
	code := s.Send(t, "a", "POST", "/v1/teams/"+team+"/invites", "", 200)["code"].(string)
	s.Send(t, device, "POST", "/v1/invites/accept", `{"code":"`+code+`"}`, 200)
	for _, m := range s.Send(t, device, "GET", "/v1/orgs/"+org+"/members", "", 200)["members"].([]any) {
		if m := m.(testkit.Object); m["isCurrentUser"] == true {
			return m["userId"].(string)
		}
	}
	t.Fatal("the person who joined is not listed")
	return ""
}

// owners counts them in the database, where a wrong number cannot hide.
func owners(t *testing.T, s *testkit.Team, org string) (n int) {
	t.Helper()
	if err := s.Pool.QueryRow(s.Ctx, "SELECT count(*) FROM org_members WHERE org_id = $1 AND role = 'owner'", org).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

// events are the organization's history as actor, person, previous role and new role.
func events(t *testing.T, s *testkit.Team, org string) (found [][4]string) {
	t.Helper()
	rows, err := s.Pool.Query(s.Ctx, `SELECT actor_id::text, user_id::text, coalesce(previous_role, ''), coalesce(new_role, '')
        FROM org_member_events WHERE org_id = $1 ORDER BY id`, org)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	for rows.Next() {
		var event [4]string
		if err := rows.Scan(&event[0], &event[1], &event[2], &event[3]); err != nil {
			t.Fatal(err)
		}
		found = append(found, event)
	}
	if err := rows.Err(); err != nil {
		t.Fatal(err)
	}
	return found
}

func TestTransferOwnership(t *testing.T) {
	s := testkit.NewTeam(t)
	members := "/v1/orgs/" + s.Org + "/members/"
	a, b := s.UserA, s.UserB
	d := join(t, s, "d", s.Org, s.Path[len("/v1/teams/"):])
	role := func(device string) string {
		t.Helper()
		return organization(t, s.Send(t, device, "GET", "/v1/orgs", "", 200), s.Org)["role"].(string)
	}

	s.Send(t, "", "PATCH", members+b, makeOwner, 401)
	s.Send(t, "b", "PATCH", members+d, makeOwner, 403)
	s.Send(t, "c", "PATCH", members+b, makeOwner, 403)
	s.Send(t, "a", "PATCH", members+a, makeOwner, 403)
	s.Send(t, "a", "PATCH", members+s.Outsider, makeOwner, 404)
	s.Send(t, "a", "PATCH", members+b, makeAdmin, 204)
	s.Send(t, "b", "PATCH", members+d, makeOwner, 403)
	s.Send(t, "b", "PATCH", members+a, makeOwner, 403)
	if role("a") != "owner" || owners(t, s, s.Org) != 1 {
		t.Fatal("a refused transfer changed the owner")
	}

	// The second half fails here, so the first half must be undone too.
	if _, err := s.Pool.Exec(s.Ctx, "ALTER TABLE org_member_events ADD CONSTRAINT reject_test_change CHECK (new_role IS DISTINCT FROM 'owner') NOT VALID"); err != nil {
		t.Fatal(err)
	}
	s.Send(t, "a", "PATCH", members+d, makeOwner, 500)
	if role("a") != "owner" || role("d") != "member" || owners(t, s, s.Org) != 1 {
		t.Fatal("half a transfer was saved")
	}
	if _, err := s.Pool.Exec(s.Ctx, "ALTER TABLE org_member_events DROP CONSTRAINT reject_test_change"); err != nil {
		t.Fatal(err)
	}

	s.Send(t, "a", "PATCH", members+b, makeOwner, 204)
	if role("a") != "admin" || role("b") != "owner" || owners(t, s, s.Org) != 1 {
		t.Fatal("the organization was not handed over")
	}
	// The former owner is an admin like any other, and the new owner is protected.
	s.Send(t, "a", "PATCH", members+b, makeOwner, 403)
	s.Send(t, "a", "PATCH", members+d, makeOwner, 403)
	s.Send(t, "a", "PATCH", members+b, makeMember, 403)
	s.Send(t, "a", "DELETE", members+b, "", 403)
	s.Send(t, "b", "PATCH", members+a, makeMember, 204)
	s.Send(t, "b", "PATCH", members+d, makeOwner, 204)
	if role("b") != "admin" || role("d") != "owner" || owners(t, s, s.Org) != 1 {
		t.Fatal("a member did not become the owner")
	}

	want := [][4]string{
		{a, a, "", "owner"}, {b, b, "", "member"}, {d, d, "", "member"}, {a, b, "member", "admin"},
		{a, a, "owner", "admin"}, {a, b, "admin", "owner"}, {b, a, "admin", "member"},
		{b, b, "owner", "admin"}, {b, d, "member", "owner"},
	}
	got := events(t, s, s.Org)
	if len(got) != len(want) {
		t.Fatalf("history has %d events, want %d: %v", len(got), len(want), got)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("event %d is %v, want %v", i, got[i], want[i])
		}
	}
}

// Requests that arrive together never leave an organization with two owners or with none.
func TestOwnershipTogether(t *testing.T) {
	s := testkit.NewTeam(t)
	for round := range 8 {
		created := s.Send(t, "a", "POST", "/v1/orgs", `{"organizationName":"Round","teamName":"Team"}`, 200)
		team, org := created["selectedTeamId"].(string), ""
		for _, o := range created["organizations"].([]any) {
			if o := o.(testkit.Object); teams(o)[team] != nil {
				org = o["id"].(string)
			}
		}
		members := "/v1/orgs/" + org + "/members/"
		d, e, f := join(t, s, "d", org, team), join(t, s, "e", org, team), join(t, s, "f", org, team)
		together := []struct{ method, path, body string }{
			{"PATCH", members + d, makeOwner}, {"PATCH", members + e, makeOwner}, {"PATCH", members + f, makeOwner},
			{"DELETE", members + d, ""}, {"PATCH", members + e, makeAdmin}, {"DELETE", members + f, ""},
		}
		codes := make(chan int, len(together))
		for _, request := range together {
			go func() { codes <- s.Do("a", request.method, request.path, s.NewOp(), request.body).Code }()
		}
		transfers := 0
		for i := range together {
			code := <-codes
			if code != 204 && code != 403 && code != 404 {
				t.Fatalf("round %d: request %d returned %d", round, i, code)
			}
		}
		for _, event := range events(t, s, org) {
			if event[3] == "owner" && event[2] != "" {
				transfers++
			}
		}
		if n := owners(t, s, org); n != 1 || transfers > 1 {
			t.Fatalf("round %d: %d owners after %d transfers", round, n, transfers)
		}
	}
}
