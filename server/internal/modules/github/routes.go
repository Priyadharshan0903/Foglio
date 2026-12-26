package github

import (
	"net/http"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
)

// Register adds the routes that need a signed-in person.
func Register(router *httpapi.Router, service *Service) {
	h := handler{service}
	router.Handle("GET /v1/orgs/{org}/github", httpapi.SmallBody, h.show)
	router.Handle("POST /v1/orgs/{org}/github/connect", httpapi.SmallBody, h.connect)
	router.Handle("POST /v1/orgs/{org}/github/refresh", httpapi.SmallBody, h.refresh)
	router.Handle("DELETE /v1/orgs/{org}/github/{installation}", httpapi.SmallBody, h.disconnect)
	router.Handle("GET /v1/teams/{team}/repositories", httpapi.SmallBody, h.repositories)
	router.Handle("PUT /v1/teams/{team}/repositories/{repository}", httpapi.SmallBody, h.connectRepository)
	router.Handle("DELETE /v1/teams/{team}/repositories/{repository}", httpapi.SmallBody, h.disconnectRepository)
	router.Handle("POST /v1/teams/{team}/tasks/{task}/pull-requests", httpapi.SmallBody, h.link)
	router.Handle("DELETE /v1/teams/{team}/tasks/{task}/pull-requests/{repository}/{number}", httpapi.SmallBody, h.unlink)
}

// RegisterPages adds the pages GitHub sends a browser back to. The browser has no Foglio
// sign-in, so the secret in each link stands for the owner who started it.
func RegisterPages(mux *http.ServeMux, service *Service) {
	p := pages{service}
	mux.HandleFunc("GET /v1/github/setup", p.serve(p.setup))
	mux.HandleFunc("GET /v1/github/callback", p.serve(p.callback))
	mux.HandleFunc("POST /v1/github/confirm", p.serve(p.confirm))
}

// RegisterWebhook accepts deliveries signed with the shared secret. GitHub has no Foglio
// account, so the signature is the only proof of who sent the request.
func RegisterWebhook(mux *http.ServeMux, service *Service, secret string) {
	mux.HandleFunc("POST /v1/webhooks/github", webhook{service, secret}.receive)
}
