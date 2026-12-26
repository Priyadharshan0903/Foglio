package github

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"
	"strings"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/jackc/pgx/v5/pgtype"
)

// Pull request events are usually tens of kilobytes. The limit applies before the
// signature can be checked, so keep it far below GitHub's own 25 MB cap.
const maxWebhookBytes = 2 << 20

const reviewEvent = "pull_request_review"

type webhook struct {
	service *Service
	secret  string
}

// receive answers 204 to events Foglio does not use, so GitHub does not show them as failed.
func (h webhook) receive(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "application/json")
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxWebhookBytes))
	var tooLarge *http.MaxBytesError
	switch {
	case errors.As(err, &tooLarge):
		err = httpapi.NewError(413, "This delivery is too large.")
	case err != nil:
		err = httpapi.BadInput
	case !validSignature(h.secret, r.Header.Get("X-Hub-Signature-256"), body):
		err = httpapi.NewError(401, "The webhook signature is missing or invalid.")
	default:
		switch name := r.Header.Get("X-GitHub-Event"); name {
		case "installation", "installation_repositories":
			err = h.accessChanged(r.Context(), body)
		case "pull_request", reviewEvent:
			err = h.pullRequest(r, name, body)
		}
	}
	if err != nil {
		httpapi.WriteError(r.Context(), w, err, h.service.logger)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// accessChanged asks GitHub for the current state instead of trusting the event, so
// late or repeated events are harmless.
func (h webhook) accessChanged(ctx context.Context, body []byte) error {
	var event struct {
		Installation struct {
			ID int64 `json:"id"`
		} `json:"installation"`
	}
	if json.Unmarshal(body, &event) != nil || event.Installation.ID <= 0 {
		return httpapi.BadInput
	}
	// GitHub stops waiting after ten seconds.
	ctx, cancel := context.WithTimeout(ctx, 9*time.Second)
	defer cancel()
	return h.service.AccessChanged(ctx, event.Installation.ID)
}

func (h webhook) pullRequest(r *http.Request, name string, body []byte) error {
	if media, _, err := mime.ParseMediaType(r.Header.Get("Content-Type")); err != nil || media != "application/json" {
		return httpapi.NewError(415, "Set the webhook content type to application/json.")
	}
	var delivery pgtype.UUID
	var event Event
	if delivery.Scan(r.Header.Get("X-GitHub-Delivery")) != nil || json.Unmarshal(body, &event) != nil || !event.valid(name) {
		return httpapi.BadInput
	}
	if err := h.service.SaveDelivery(r.Context(), delivery, name, event); err != nil {
		h.service.logger.ErrorContext(r.Context(), "github delivery failed", "delivery", delivery.String(), "event", name, logging.Cause(err))
		return httpapi.NewError(500, "Foglio could not save this delivery. Redeliver it from GitHub.")
	}
	return nil
}

func validSignature(secret, header string, body []byte) bool {
	digest, ok := strings.CutPrefix(header, "sha256=")
	got, err := hex.DecodeString(digest)
	if !ok || err != nil {
		return false
	}
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write(body)
	return hmac.Equal(got, mac.Sum(nil))
}
