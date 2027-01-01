package orgs_test

import (
	"sync"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

// newOrganization is one more that device "a" owns, with its first team.
func newOrganization(t *testing.T, s *testkit.Team) (org, team string) {
	t.Helper()
	created := s.Send(t, "a", "POST", "/v1/orgs", `{"organizationName":"Round","teamName":"Team"}`, 200)
	team = created["selectedTeamId"].(string)
	for _, o := range created["organizations"].([]any) {
		if o := o.(testkit.Object); teams(o)[team] != nil {
			return o["id"].(string), team
		}
	}
	t.Fatal("the new organization is missing")
	return "", ""
}

func TestLeaveOrganization(t *testing.T) {
	s := testkit.NewTeam(t)
	org, leave := "/v1/orgs/"+s.Org, "/v1/orgs/"+s.Org+"/membership"
	a, b, first := s.UserA, s.UserB, s.Path[len("/v1/teams/"):]
	d := join(t, s, "d", s.Org, first)
	second := "/v1/teams/" + s.Send(t, "a", "POST", org+"/teams", `{"teamName":"Design"}`, 200)["selectedTeamId"].(string)
	s.Send(t, "a", "PUT", second+"/members/"+b, "", 204)

	s.Send(t, "", "DELETE", leave, "", 401)
	s.Send(t, "c", "DELETE", leave, "", 403)
	s.Send(t, "b", "DELETE", "/v1/orgs/nope/membership", "", 400)
	s.Send(t, "b", "DELETE", "/v1/orgs/"+testkit.ID(1)+"/membership", "", 403)
	s.Send(t, "b", "DELETE", leave, `{}`, 400)
	s.Send(t, "a", "DELETE", leave, "", 409)
	if owners(t, s, s.Org) != 1 {
		t.Fatal("the owner left the organization")
	}

	left := s.Send(t, "b", "DELETE", leave, "", 200)
	if rest := left["organizations"].([]any); len(rest) != 0 {
		t.Fatalf("someone who left still has %v", rest)
	}
	for _, path := range []string{org + "/members", s.Path + "/members", second + "/members", s.Path + "/changes"} {
		s.Send(t, "b", "GET", path, "", 403)
	}
	s.Send(t, "b", "DELETE", leave, "", 403)
	if n := len(s.Send(t, "a", "GET", org+"/members", "", 200)["members"].([]any)); n != 2 {
		t.Fatalf("%d members are listed after one of three left", n)
	}

	// An admin leaves like a member. The owner can leave once someone else owns it.
	s.Send(t, "a", "PATCH", org+"/members/"+d, makeAdmin, 204)
	s.Send(t, "d", "DELETE", leave, "", 200)
	e := join(t, s, "e", s.Org, first)
	s.Send(t, "a", "PATCH", org+"/members/"+e, makeOwner, 204)
	s.Send(t, "a", "DELETE", leave, "", 200)
	s.Send(t, "e", "DELETE", leave, "", 409)
	if owners(t, s, s.Org) != 1 {
		t.Fatal("the organization lost its owner")
	}

	// Coming back takes a new code, and gives no role back.
	code := s.Send(t, "e", "POST", s.Path+"/invites", "", 200)["code"].(string)
	back := s.Send(t, "a", "POST", "/v1/invites/accept", `{"code":"`+code+`"}`, 200)
	testkit.Expect(t, organization(t, back, s.Org), testkit.Object{"role": "member"})

	want := [][4]string{
		{a, a, "", "owner"}, {b, b, "", "member"}, {d, d, "", "member"}, {b, b, "member", ""},
		{a, d, "member", "admin"}, {d, d, "admin", ""}, {e, e, "", "member"},
		{a, a, "owner", "admin"}, {a, e, "member", "owner"}, {a, a, "admin", ""}, {a, a, "", "member"},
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

func TestTeamMembership(t *testing.T) {
	s := testkit.NewTeam(t)
	org, first := "/v1/orgs/"+s.Org, s.Path
	a, b := s.UserA, s.UserB
	d := join(t, s, "d", s.Org, first[len("/v1/teams/"):])
	second := "/v1/teams/" + s.Send(t, "a", "POST", org+"/teams", `{"teamName":"Design"}`, 200)["selectedTeamId"].(string)
	// open is the role someone has in the organization, and the teams they can open.
	open := func(device string) (string, map[string]testkit.Object) {
		t.Helper()
		o := organization(t, s.Send(t, device, "GET", "/v1/orgs", "", 200), s.Org)
		return o["role"].(string), teams(o)
	}
	on := func(team string) int {
		t.Helper()
		return len(s.Send(t, "a", "GET", team+"/members", "", 200)["members"].([]any))
	}
	subscriptions := func(team, user string) (n int) {
		t.Helper()
		if err := s.Pool.QueryRow(s.Ctx, "SELECT count(*) FROM task_subscribers WHERE team_id = $1 AND user_id = $2", team[len("/v1/teams/"):], user).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}

	// Adding someone takes an owner or admin who is on the team, and a person in the organization.
	s.Send(t, "", "PUT", second+"/members/"+b, "", 401)
	s.Send(t, "b", "PUT", second+"/members/"+b, "", 403)
	s.Send(t, "c", "PUT", second+"/members/"+b, "", 403)
	s.Send(t, "a", "PUT", s.OtherPath+"/members/"+b, "", 403)
	s.Send(t, "a", "PUT", "/v1/teams/"+testkit.ID(1)+"/members/"+b, "", 403)
	s.Send(t, "a", "PUT", second+"/members/"+s.Outsider, "", 404)
	s.Send(t, "a", "PUT", second+"/members/nope", "", 400)
	s.Send(t, "a", "PUT", "/v1/teams/nope/members/"+b, "", 400)
	s.Send(t, "a", "PUT", second+"/members/"+b, `{}`, 400)
	s.Send(t, "a", "PUT", second+"/members/"+b, "", 204)
	s.Send(t, "a", "PUT", second+"/members/"+b, "", 204)
	if _, can := open("b"); len(can) != 2 || on(second) != 2 {
		t.Fatalf("the person was not added once: %v", can)
	}
	s.Send(t, "b", "PUT", second+"/members/"+d, "", 403)
	s.Send(t, "a", "PATCH", org+"/members/"+b, makeAdmin, 204)
	third := "/v1/teams/" + s.Send(t, "b", "POST", org+"/teams", `{"teamName":"Research"}`, 200)["selectedTeamId"].(string)
	s.Send(t, "a", "PUT", third+"/members/"+d, "", 403)
	s.Send(t, "b", "PUT", third+"/members/"+d, "", 204)

	// Leaving one team closes it for that person and leaves their other teams alone.
	s.Send(t, "", "DELETE", second+"/membership", "", 401)
	s.Send(t, "c", "DELETE", second+"/membership", "", 403)
	s.Send(t, "d", "DELETE", second+"/membership", "", 403)
	s.Send(t, "b", "DELETE", "/v1/teams/nope/membership", "", 400)
	s.Send(t, "b", "DELETE", second+"/membership", `{}`, 400)
	s.Send(t, "b", "POST", first+"/tasks", testkit.NewTask(1, ""), 200)
	s.Send(t, "b", "POST", second+"/tasks", testkit.NewTask(2, ""), 200)
	if subscriptions(second, b) != 1 {
		t.Fatal("the person does not follow the task they created")
	}
	pending := s.Send(t, "b", "POST", second+"/invites", "", 200)["code"].(string)
	left := organization(t, s.Send(t, "b", "DELETE", second+"/membership", "", 200), s.Org)
	if can := teams(left); left["role"] != "admin" || len(can) != 2 || can[second[len("/v1/teams/"):]] != nil {
		t.Fatalf("leaving one team changed something else: %v", left)
	}
	s.Send(t, "b", "GET", second+"/changes", "", 403)
	s.Send(t, "b", "GET", second+"/members", "", 403)
	s.Send(t, "b", "POST", second+"/tasks", testkit.NewTask(3, ""), 403)
	s.Send(t, "b", "PATCH", second, `{"name":"Mine"}`, 403)
	s.Send(t, "b", "DELETE", second+"/membership", "", 403)
	s.Send(t, "e", "POST", "/v1/invites/accept", `{"code":"`+pending+`"}`, 400)
	s.Send(t, "b", "GET", first+"/changes", "", 200)
	s.Send(t, "b", "POST", first+"/tasks", testkit.NewTask(4, ""), 200)
	s.Send(t, "b", "GET", third+"/members", "", 200)
	kept := false
	for _, change := range s.Send(t, "a", "GET", second+"/changes", "", 200)["changes"].([]any) {
		kept = kept || change.(testkit.Object)["id"] == testkit.ID(2)
	}
	if !kept || subscriptions(second, b) != 0 || subscriptions(first, b) != 2 {
		t.Fatal("the task must stay, and only this team's subscriptions go")
	}
	s.Send(t, "a", "DELETE", second+"/membership", "", 409)
	if on(second) != 1 {
		t.Fatal("the last person left the team")
	}

	// Removing someone from one team follows the rule for removing them from the organization.
	s.Send(t, "", "DELETE", first+"/members/"+d, "", 401)
	s.Send(t, "d", "DELETE", first+"/members/"+b, "", 403)
	s.Send(t, "c", "DELETE", first+"/members/"+b, "", 403)
	s.Send(t, "b", "DELETE", first+"/members/"+a, "", 403)
	s.Send(t, "b", "DELETE", first+"/members/"+b, "", 403)
	s.Send(t, "a", "DELETE", third+"/members/"+d, "", 403)
	s.Send(t, "a", "DELETE", "/v1/teams/"+testkit.ID(1)+"/members/"+d, "", 403)
	s.Send(t, "a", "DELETE", first+"/members/"+s.Outsider, "", 404)
	s.Send(t, "a", "DELETE", second+"/members/"+d, "", 404)
	s.Send(t, "a", "DELETE", first+"/members/nope", "", 400)
	s.Send(t, "a", "DELETE", first+"/members/"+d, `{}`, 400)
	s.Send(t, "a", "PATCH", org+"/members/"+d, makeAdmin, 204)
	s.Send(t, "b", "DELETE", first+"/members/"+d, "", 403)
	s.Send(t, "a", "PATCH", org+"/members/"+d, makeMember, 204)
	s.Send(t, "b", "DELETE", first+"/members/"+d, "", 204)
	s.Send(t, "b", "DELETE", first+"/members/"+d, "", 404)
	s.Send(t, "d", "GET", first+"/members", "", 403)
	s.Send(t, "d", "GET", third+"/members", "", 200)
	if role, can := open("d"); role != "member" || len(can) != 1 {
		t.Fatalf("removal from one team changed something else: %s %v", role, can)
	}
	s.Send(t, "a", "DELETE", first+"/members/"+b, "", 204)
	if role, can := open("b"); role != "admin" || len(can) != 1 || on(first) != 1 {
		t.Fatalf("an owner could not take an admin off one team: %s %v", role, can)
	}

	// Nobody left the organization, so its history has only the three people who joined
	// and the three role changes.
	if got := events(t, s, s.Org); len(got) != 6 {
		t.Fatalf("team changes wrote organization history: %v", got)
	}
}

// Requests that arrive together leave every team with a member and every organization
// with its owner.
func TestLeavingTogether(t *testing.T) {
	s := testkit.NewTeam(t)
	both := func(first, second func() int) (int, int) {
		var wg sync.WaitGroup
		var one, other int
		wg.Go(func() { one = first() })
		wg.Go(func() { other = second() })
		wg.Wait()
		return one, other
	}
	for round := range 8 {
		team := "/v1/teams/" + s.Send(t, "a", "POST", "/v1/orgs/"+s.Org+"/teams", `{"teamName":"Round"}`, 200)["selectedTeamId"].(string)
		s.Send(t, "a", "PUT", team+"/members/"+s.UserB, "", 204)
		one, other := both(
			func() int { return s.Do("a", "DELETE", team+"/membership", s.NewOp(), "").Code },
			func() int { return s.Do("b", "DELETE", team+"/membership", s.NewOp(), "").Code },
		)
		var members int
		if err := s.Pool.QueryRow(s.Ctx, "SELECT count(*) FROM team_members WHERE team_id = $1", team[len("/v1/teams/"):]).Scan(&members); err != nil {
			t.Fatal(err)
		}
		if one+other != 200+409 || members != 1 {
			t.Fatalf("round %d: leaving returned %d and %d, and the team has %d members", round, one, other, members)
		}
	}
	for round := range 8 {
		org, team := newOrganization(t, s)
		d := join(t, s, "d", org, team)
		transfer, leave := both(
			func() int { return s.Do("a", "PATCH", "/v1/orgs/"+org+"/members/"+d, s.NewOp(), makeOwner).Code },
			func() int { return s.Do("d", "DELETE", "/v1/orgs/"+org+"/membership", s.NewOp(), "").Code },
		)
		handed, gone := transfer == 204 && leave == 409, transfer == 404 && leave == 200
		if !handed && !gone || owners(t, s, org) != 1 {
			t.Fatalf("round %d: the transfer returned %d and leaving %d, with %d owners", round, transfer, leave, owners(t, s, org))
		}
	}
}
