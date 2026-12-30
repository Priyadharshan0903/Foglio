package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/Priyadharshan0903/Foglio/server/internal/modules/comments"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/cycles"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/github"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/inbox"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/notes"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/orgs"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/projects"
	"github.com/Priyadharshan0903/Foglio/server/internal/modules/tasks"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/changefeed"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/database"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/githubapp"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/httpapi"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/logging"
	"github.com/Priyadharshan0903/Foglio/server/internal/platform/signin"
	"github.com/jackc/pgx/v5/pgxpool"
)

func main() {
	logger := logging.New(os.Stdout)
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if err := run(ctx, os.Args[1:], logger); err != nil {
		logger.ErrorContext(ctx, "foglio server stopped", "reason", err)
		os.Exit(1)
	}
}

func run(ctx context.Context, args []string, logger *slog.Logger) error {
	if len(args) > 1 || (len(args) == 1 && args[0] != "migrate") {
		return errors.New("usage: foglio [migrate]")
	}
	dsn := strings.TrimSpace(os.Getenv("DATABASE_URL"))
	if dsn == "" {
		return errors.New("DATABASE_URL is required")
	}
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		return errors.New("invalid DATABASE_URL")
	}
	defer pool.Close()

	if len(args) == 1 {
		migrationCtx, cancel := context.WithTimeout(ctx, 2*time.Minute)
		defer cancel()
		if err := database.Migrate(migrationCtx, pool); err != nil {
			return fmt.Errorf("migration failed, check database connectivity and schema permissions: %s", logging.Describe(err))
		}
		logger.InfoContext(ctx, "migrations complete")
		return nil
	}

	webhookSecret := os.Getenv("GITHUB_WEBHOOK_SECRET")
	if webhookSecret != "" && len(webhookSecret) < 32 {
		return errors.New("GITHUB_WEBHOOK_SECRET must be at least 32 characters, or unset to disable GitHub webhooks")
	}
	app, err := githubAppFromEnv()
	if err != nil {
		return fmt.Errorf("GitHub App settings: %w", err)
	}
	localDev := os.Getenv("FOGLIO_LOCAL_DEV") == "1"
	people, err := signInFromEnv(localDev)
	if err != nil {
		return fmt.Errorf("sign-in settings: %w", err)
	}
	addr := os.Getenv("HTTP_ADDR")
	if addr == "" {
		addr = "127.0.0.1:8788"
	}
	listener, err := net.Listen("tcp", addr)
	if err != nil {
		return fmt.Errorf("listen: %w", err)
	}
	mux := httpapi.New(database.New(pool).CheckSchema, logger)
	taskService := tasks.NewService(pool, github.PullRequests{}, projects.Named{}, inbox.Notifier{})
	githubService := github.NewService(pool, app, taskService, logger)
	switch {
	case localDev:
		addTeamRoutes(mux, pool, orgs.LocalDevice, taskService, githubService, logger)
	case people != nil:
		addTeamRoutes(mux, pool, people.Check, taskService, githubService, logger)
	default:
		logger.InfoContext(ctx, "team routes are off until sign-in is set up")
	}
	if app != nil && (localDev || people != nil) {
		github.RegisterPages(mux, githubService)
	}
	if webhookSecret != "" {
		github.RegisterWebhook(mux, githubService, webhookSecret)
	}
	server := &http.Server{
		Handler:           httpapi.Observe(mux, logger),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      15 * time.Second,
		IdleTimeout:       time.Minute,
		MaxHeaderBytes:    32 << 10,
		ErrorLog:          slog.NewLogLogger(logger.Handler(), slog.LevelError),
	}
	go githubService.KeepUp(ctx)
	go database.WatchDelay(ctx, pool, logger)
	logger.InfoContext(ctx, "team API listening", "address", listener.Addr().String())
	result := make(chan error, 1)
	go func() { result <- server.Serve(listener) }()
	select {
	case err := <-result:
		return err
	case <-ctx.Done():
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		return server.Shutdown(shutdownCtx)
	}
}

// addTeamRoutes connects every module. A new module is added here and in testkit.
func addTeamRoutes(mux *http.ServeMux, pool *pgxpool.Pool, signIn httpapi.SignIn, taskService *tasks.Service, githubService *github.Service, logger *slog.Logger) {
	orgService := orgs.NewService(pool)
	router := &httpapi.Router{Mux: mux, SignIn: signIn, FindUser: orgService.FindUser, Logger: logger}
	orgs.Register(router, orgService)
	tasks.Register(router, taskService)
	github.Register(router, githubService)
	notes.Register(router, notes.NewService(pool))
	comments.Register(router, comments.NewService(pool, inbox.Notifier{}))
	cycles.Register(router, cycles.NewService(pool))
	inbox.Register(router, inbox.NewService(pool))
	projects.Register(router, projects.NewService(pool))
	changefeed.Register(router, pool, map[string]changefeed.Loader{
		tasks.Kind:       changefeed.Items(taskService.Load),
		tasks.StatusKind: changefeed.Items(tasks.LoadStatuses),
		tasks.LabelKind:  changefeed.Items(tasks.LoadLabels),
		comments.Kind:    changefeed.Items(comments.Load),
		cycles.Kind:      changefeed.Items(cycles.Load),
		projects.Kind:    changefeed.Items(projects.Load),
		notes.Kind:       changefeed.Items(notes.Load),
	})
}

// signInFromEnv returns nil when sign-in is not set up. Local development accepts any
// device, so a server that has real accounts refuses to start with it.
func signInFromEnv(localDev bool) (*signin.Verifier, error) {
	issuer, audience := os.Getenv("FOGLIO_SIGN_IN_ISSUER"), os.Getenv("FOGLIO_SIGN_IN_AUDIENCE")
	if issuer == "" && audience == "" {
		return nil, nil
	}
	if localDev {
		return nil, errors.New("turn off FOGLIO_LOCAL_DEV to use real sign-in")
	}
	return signin.New(issuer, audience)
}

// githubAppFromEnv returns nil when no GitHub App is set up. Half a setup is an error,
// so a typo cannot silently turn the feature off.
func githubAppFromEnv() (*githubapp.Client, error) {
	config := githubapp.Config{
		Slug: os.Getenv("GITHUB_APP_SLUG"), ClientID: os.Getenv("GITHUB_APP_CLIENT_ID"),
		ClientSecret: os.Getenv("GITHUB_APP_CLIENT_SECRET"), PrivateKey: os.Getenv("GITHUB_APP_PRIVATE_KEY"),
	}
	if config == (githubapp.Config{}) {
		return nil, nil
	}
	if config.PublicURL = os.Getenv("FOGLIO_PUBLIC_URL"); config.PublicURL == "" {
		config.PublicURL = "http://127.0.0.1:8788"
	}
	return githubapp.New(config)
}
