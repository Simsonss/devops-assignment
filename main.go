package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	if err := run(logger); err != nil {
		logger.Error("server failed", "error", err.Error())
		os.Exit(1)
	}
}

func run(logger *slog.Logger) (err error) {
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	drainDelay, err := durationFromEnv("SHUTDOWN_DRAIN_DELAY", 5*time.Second)
	if err != nil {
		return err
	}
	shutdownTimeout, err := durationFromEnv("SHUTDOWN_TIMEOUT", 15*time.Second)
	if err != nil {
		return err
	}

	stopTelemetry, err := setupTelemetry(ctx)
	if err != nil {
		return fmt.Errorf("set up telemetry: %w", err)
	}
	defer func() {
		// ctx is already cancelled here, so flushing needs its own deadline.
		flushCtx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		if flushErr := stopTelemetry(flushCtx); flushErr != nil {
			logger.Warn("telemetry flush failed", "error", flushErr.Error())
		}
	}()

	ln, err := net.Listen("tcp", ":8080")
	if err != nil {
		return err
	}
	logger.Info("server started", "address", ln.Addr().String())
	s := newServer(logger)
	return s.serve(ctx, ln, s.handler(), drainDelay, shutdownTimeout)
}

// serve runs until ctx is cancelled, then stops without dropping requests:
// it fails the readiness probe, keeps serving for drainDelay while load
// balancers remove this instance, and finally waits for running requests.
func (s *server) serve(ctx context.Context, ln net.Listener, h http.Handler, drainDelay, shutdownTimeout time.Duration) error {
	srv := &http.Server{
		Handler:           h,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}
	failed := make(chan error, 1)
	go func() { failed <- srv.Serve(ln) }()
	s.ready.Store(true)

	select {
	case err := <-failed:
		return err
	case <-ctx.Done():
	}

	s.ready.Store(false)
	s.logger.Info("shutdown started", "drain_delay", drainDelay.String())
	time.Sleep(drainDelay)

	shutdownCtx, cancel := context.WithTimeout(context.Background(), shutdownTimeout)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		return fmt.Errorf("graceful shutdown: %w", err)
	}
	if err := <-failed; !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	s.logger.Info("server stopped")
	return nil
}

func getHello(w http.ResponseWriter, r *http.Request) {
	name := r.URL.Query().Get("name")
	io.WriteString(w, "Hello "+name+"\n")
}

func durationFromEnv(key string, fallback time.Duration) (time.Duration, error) {
	value := os.Getenv(key)
	if value == "" {
		return fallback, nil
	}
	d, err := time.ParseDuration(value)
	if err != nil {
		return 0, fmt.Errorf("%s: %w", key, err)
	}
	return d, nil
}
