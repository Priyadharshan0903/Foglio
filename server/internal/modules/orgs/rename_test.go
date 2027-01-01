package orgs_test

import (
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

// organization finds one by ID in a memberships answer.
func organization(t *testing.T, memberships testkit.Object, id string) testkit.Object {
	t.Helper()
	for _, o := range memberships["organizations"].([]any) {
		if o := o.(testkit.Object); o["id"] == id {
			return o
		}
	}
	t.Fatalf("organization %s is missing", id)
	return nil
}

// teams are those the person can open in one organization, by ID.
func teams(o testkit.Object) map[string]testkit.Object {
	found := map[string]testkit.Object{}
	for _, team := range o["teams"].([]any) {
		team := team.(testkit.Object)
		found[team["id"].(string)] = team
	}
	return found
}

func TestRename(t *testing.T) {
	s := testkit.NewTeam(t)
	org, team := "/v1/orgs/"+s.Org, s.Path
	teamID := strings.TrimPrefix(team, "/v1/teams/")
	const studio = `{"name":"Studio 2"}`
	seen := func(device string) testkit.Object {
		t.Helper()
		return organization(t, s.Send(t, device, "GET", "/v1/orgs", "", 200), s.Org)
	}

	renamed := s.Send(t, "a", "PATCH", org, `{"name":"  North Studio "}`, 200)
	testkit.Expect(t, organization(t, renamed, s.Org), testkit.Object{"name": "North Studio", "role": "owner"})
	if _, chosen := renamed["selectedTeamId"]; chosen {
		t.Fatal("renaming must not choose a team to open")
	}
	testkit.Expect(t, seen("b"), testkit.Object{"name": "North Studio"})

	renamed = s.Send(t, "a", "PATCH", team, `{"name":" Core "}`, 200)
	testkit.Expect(t, teams(organization(t, renamed, s.Org))[teamID], testkit.Object{"name": "Core", "ticketKey": "PLAT"})
	testkit.Expect(t, teams(seen("b"))[teamID], testkit.Object{"name": "Core"})

	longest := strings.Repeat("é", 120)
	s.Send(t, "a", "PATCH", org, `{"name":"`+longest+`"}`, 200)
	s.Send(t, "a", "PATCH", team, `{"name":"`+longest+`"}`, 200)
	for _, body := range []string{
		`{}`, `{"name":""}`, `{"name":"   "}`, `{"name":"` + longest + `é"}`, `{"name":"two\nlines"}`, `{"name":7}`,
		`{"name":"Studio","ticketKey":"NEW"}`, studio + studio,
	} {
		s.Send(t, "a", "PATCH", org, body, 400)
		s.Send(t, "a", "PATCH", team, body, 400)
	}
	s.Send(t, "a", "PATCH", "/v1/orgs/nope", studio, 400)
	s.Send(t, "a", "PATCH", "/v1/teams/nope", studio, 400)

	// A member, someone from another organization and an unknown ID are all refused.
	for _, path := range []string{org, team} {
		s.Send(t, "", "PATCH", path, studio, 401)
		s.Send(t, "b", "PATCH", path, studio, 403)
		s.Send(t, "c", "PATCH", path, studio, 403)
	}
	s.Send(t, "a", "PATCH", s.OtherPath, studio, 403)
	s.Send(t, "a", "PATCH", "/v1/orgs/"+testkit.ID(1), studio, 403)
	s.Send(t, "a", "PATCH", "/v1/teams/"+testkit.ID(1), studio, 403)
	testkit.Expect(t, seen("a"), testkit.Object{"name": longest})
	testkit.Expect(t, teams(seen("a"))[teamID], testkit.Object{"name": longest, "ticketKey": "PLAT"})

	// An admin renames the organization, and only the teams they are on.
	second := s.Send(t, "a", "POST", org+"/teams", `{"teamName":"Design"}`, 200)["selectedTeamId"].(string)
	s.Send(t, "a", "PATCH", org+"/members/"+s.UserB, `{"role":"admin"}`, 204)
	testkit.Expect(t, organization(t, s.Send(t, "b", "PATCH", org, studio, 200), s.Org), testkit.Object{"name": "Studio 2", "role": "admin"})
	s.Send(t, "b", "PATCH", team, `{"name":"Platform 2"}`, 200)
	s.Send(t, "b", "PATCH", "/v1/teams/"+second, studio, 403)
	s.Send(t, "a", "PATCH", "/v1/teams/"+second, `{"name":"Brand"}`, 200)
	all := teams(seen("a"))
	testkit.Expect(t, all[teamID], testkit.Object{"name": "Platform 2", "ticketKey": "PLAT"})
	testkit.Expect(t, all[second], testkit.Object{"name": "Brand", "ticketKey": "DESI"})

	// The other organization, which began with the same names, was never touched.
	other := s.Send(t, "c", "GET", "/v1/orgs", "", 200)["organizations"].([]any)[0].(testkit.Object)
	testkit.Expect(t, other, testkit.Object{"name": "Studio"})
	testkit.Expect(t, other["teams"].([]any)[0].(testkit.Object), testkit.Object{"name": "Platform"})
}
