package main

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	sdktrace "go.opentelemetry.io/otel/sdk/trace"

	"go.opentelemetry.io/otel"
)

func discardLogger() *slog.Logger { return slog.New(slog.NewJSONHandler(io.Discard, nil)) }

func get(t *testing.T, h http.Handler, target string) *httptest.ResponseRecorder {
	t.Helper()
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, target, nil))
	return rec
}

// The response of the original application must not change.
func TestHelloResponseIsUnchanged(t *testing.T) {
	h := newServer(discardLogger()).handler()
	for target, want := range map[string]string{
		"/?name=DevOps":    "Hello DevOps\n",
		"/":                "Hello \n",
		"/any/path?name=x": "Hello x\n",
	} {
		rec := get(t, h, target)
		if rec.Code != http.StatusOK || rec.Body.String() != want {
			t.Errorf("GET %s = %d %q, want 200 %q", target, rec.Code, rec.Body.String(), want)
		}
	}
}

func TestProbes(t *testing.T) {
	s := newServer(discardLogger())
	h := s.handler()

	if code := get(t, h, "/readyz").Code; code != http.StatusServiceUnavailable {
		t.Errorf("readyz before start = %d, want 503", code)
	}
	s.ready.Store(true)
	if code := get(t, h, "/readyz").Code; code != http.StatusOK {
		t.Errorf("readyz when ready = %d, want 200", code)
	}
	s.ready.Store(false)
	if code := get(t, h, "/healthz").Code; code != http.StatusOK {
		t.Errorf("healthz while draining = %d, want 200: liveness must not depend on readiness", code)
	}
}

func TestAccessLogCarriesTraceID(t *testing.T) {
	previous := otel.GetTracerProvider()
	tp := sdktrace.NewTracerProvider()
	otel.SetTracerProvider(tp)
	t.Cleanup(func() { otel.SetTracerProvider(previous) })

	var buf bytes.Buffer
	get(t, newServer(slog.New(slog.NewJSONHandler(&buf, nil))).handler(), "/?name=secret")

	var line map[string]any
	if err := json.Unmarshal(buf.Bytes(), &line); err != nil {
		t.Fatalf("access log is not one JSON line: %v: %q", err, buf.String())
	}
	if id, _ := line["trace_id"].(string); len(id) != 32 {
		t.Errorf("trace_id = %q, want 32 hex characters", id)
	}
	if strings.Contains(buf.String(), "secret") {
		t.Error("access log leaks query string values")
	}
}

// A request that is already running when shutdown starts must complete.
func TestShutdownDrainsInFlightRequests(t *testing.T) {
	s := newServer(discardLogger())
	started, release := make(chan struct{}), make(chan struct{})
	h := http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		close(started)
		<-release
		io.WriteString(w, "done")
	})
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	stopped := make(chan error, 1)
	go func() { stopped <- s.serve(ctx, ln, h, 10*time.Millisecond, 5*time.Second) }()

	type result struct {
		body string
		err  error
	}
	response := make(chan result, 1)
	go func() {
		res, err := http.Get("http://" + ln.Addr().String())
		if err != nil {
			response <- result{err: err}
			return
		}
		defer res.Body.Close()
		b, err := io.ReadAll(res.Body)
		response <- result{string(b), err}
	}()

	<-started
	cancel() // what SIGTERM does in main
	select {
	case err := <-stopped:
		t.Fatalf("server stopped before the request finished: %v", err)
	case <-time.After(100 * time.Millisecond):
	}
	if s.ready.Load() {
		t.Error("server still reports ready while draining")
	}
	close(release)

	if r := <-response; r.err != nil || r.body != "done" {
		t.Errorf("in-flight request = %q, %v; want \"done\"", r.body, r.err)
	}
	if err := <-stopped; err != nil {
		t.Errorf("serve returned %v, want nil", err)
	}
}
