package orgs_test

import (
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

func TestTeamMembers(t *testing.T) {
	s := testkit.NewTeam(t)
	members := func(device, path string) map[string]testkit.Object {
		t.Helper()
		found := map[string]testkit.Object{}
		for _, m := range s.Send(t, device, "GET", path+"/members", "", 200)["members"].([]any) {
			m := m.(testkit.Object)
			found[m["userId"].(string)] = m
		}
		return found
	}
	team := members("b", s.Path)
	if len(team) != 2 {
		t.Fatalf("want both teammates: %v", team)
	}
	testkit.Expect(t, team[s.UserA], testkit.Object{"role": "owner", "isCurrentUser": false})
	testkit.Expect(t, team[s.UserB], testkit.Object{"role": "member", "isCurrentUser": true})
	s.Send(t, "c", "GET", s.Path+"/members", "", 403)
	s.Send(t, "", "GET", s.Path+"/members", "", 401)
	s.Send(t, "a", "GET", "/v1/teams/nope/members", "", 400)

	// Being in the organization is not enough. Only the owner is in the second team.
	second := "/v1/teams/" + s.Send(t, "a", "POST", "/v1/orgs/"+s.Org+"/teams", `{"teamName":"Design"}`, 200)["selectedTeamId"].(string)
	s.Send(t, "b", "GET", second+"/members", "", 403)
	if team := members("a", second); len(team) != 1 || team[s.UserA] == nil {
		t.Fatalf("the second team has one member: %v", team)
	}
	s.Send(t, "a", "DELETE", "/v1/orgs/"+s.Org+"/members/"+s.UserB, "", 204)
	s.Send(t, "b", "GET", s.Path+"/members", "", 403)
	if team := members("a", s.Path); len(team) != 1 {
		t.Fatalf("someone who left must not be listed: %v", team)
	}
}
