package database_test

import (
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/Priyadharshan0903/Foglio/server/internal/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/signin"
	"github.com/Priyadharshan0903/Foglio/server/internal/signin/signintest"
	"github.com/Priyadharshan0903/Foglio/server/internal/testkit"
)

func TestSignIn(t *testing.T) {
	ctx, pool := testkit.Database(t)
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	provider := signintest.New(t)
	people, err := signin.New(provider.URL, signintest.Audience)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	httpapi.RegisterWorkspaces(httpapi.NewRouter(mux, pool, people, slog.Default()), pool, httpapi.NewGitHub(pool, nil, slog.Default()))
	type person struct{ ID, Name, Email string }
	type answer struct {
		person
		workspaceResponse
		Members []struct{ UserID, Name, Email string }
		Message string
	}
	send := func(token, method, path, body string, status int) answer {
		t.Helper()
		rec, req := httptest.NewRecorder(), httptest.NewRequest(method, path, strings.NewReader(body))
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		mux.ServeHTTP(rec, req)
		if rec.Code != status {
			t.Fatalf("%s %s returned %d, want %d: %s", method, path, rec.Code, status, rec.Body)
		}
		var got answer
		if rec.Body.Len() > 0 {
			if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
				t.Fatal(err)
			}
		}
		return got
	}
	token := func(subject, name, email string) string {
		claims := provider.Claims(subject)
		if name != "" {
			claims["name"], claims["email"] = name, email
		}
		return provider.Sign("first", claims)
	}
	count := func() (n int) {
		t.Helper()
		if err := pool.QueryRow(ctx, "SELECT count(*) FROM users").Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}

	send("", "GET", "/v1/me", "", 401)
	send(strings.Repeat("a", 64), "GET", "/v1/orgs", "", 401)
	const create = `{"organizationName":"Studio","teamName":"Platform","ticketKey":"PLAT"}`
	send(strings.Repeat("a", 64), "POST", "/v1/orgs", create, 401)
	if count() != 0 {
		t.Fatal("a refused request must not create a user")
	}

	maya := send(token("maya", "Maya Collins", "maya@example.com"), "GET", "/v1/me", "", 200).person
	if maya.ID == "" || maya.Name != "Maya Collins" || maya.Email != "maya@example.com" {
		t.Fatalf("got profile %v", maya)
	}
	if again := send(token("maya", "", ""), "GET", "/v1/me", "", 200).person; again != maya {
		t.Fatalf("a token without a name must keep the known one: %v", again)
	}
	renamed := send(token("maya", "Maya C.", "maya@studio.example"), "GET", "/v1/me", "", 200).person
	if renamed.ID != maya.ID || renamed.Name != "Maya C." || renamed.Email != "maya@studio.example" {
		t.Fatalf("a new name and email must keep the same person: %v", renamed)
	}
	if odd := send(token("maya", "Maya\u0000\n", strings.Repeat("x", 300)), "GET", "/v1/me", "", 200).person; odd != renamed {
		t.Fatalf("an unusable name must not replace a good one: %v", odd)
	}
	theo := send(token("theo", "Theo Park", "maya@studio.example"), "GET", "/v1/me", "", 200).person
	if theo.ID == maya.ID || count() != 2 {
		t.Fatal("people must never be matched by email")
	}

	first := send(token("maya", "", ""), "POST", "/v1/orgs", create, 200)
	members := "/v1/orgs/" + first.Organizations[0].ID + "/members"
	send(token("theo", "", ""), "GET", members, "", 403)
	code := send(token("maya", "", ""), "POST", "/v1/teams/"+first.SelectedTeamID+"/invites", "", 200).Code
	send(token("theo", "", ""), "POST", "/v1/invites/accept", `{"code":"`+code+`"}`, 200)
	list := send(token("theo", "", ""), "GET", members, "", 200).Members
	if len(list) != 2 || list[0].Name != "Maya C." || list[1].Name != "Theo Park" || list[1].UserID != theo.ID {
		t.Fatalf("got members %v", list)
	}

	expired := provider.Claims("maya")
	expired["exp"] = 1
	if got := send(provider.Sign("first", expired), "GET", "/v1/orgs", "", 401); got.Message != "Your session has ended. Sign in again." {
		t.Fatalf("got message %q", got.Message)
	}
	provider.AddKey("second")
	send(provider.Sign("second", provider.Claims("maya")), "GET", "/v1/orgs", "", 503)
}
