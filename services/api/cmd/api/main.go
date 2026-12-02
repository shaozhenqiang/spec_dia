// Command api is the control plane of spec_dia.
//
// M0 only exposes a health endpoint. REST/WebSocket endpoints will be added
// in M3 according to docs/01-architecture.md.
package main

import (
	"encoding/json"
	"log"
	"net/http"
	"os"
	"time"
)

// newHandler builds the routing table. It is separate from main so tests can
// exercise it with httptest without binding a port.
func newHandler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", handleHealthz)
	return mux
}

func handleHealthz(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if err := json.NewEncoder(w).Encode(map[string]string{
		"status": "ok",
		"time":   time.Now().UTC().Format(time.RFC3339),
	}); err != nil {
		log.Printf("write healthz response: %v", err)
	}
}

func main() {
	addr := os.Getenv("API_ADDR")
	if addr == "" {
		addr = ":8080"
	}

	srv := &http.Server{
		Addr:              addr,
		Handler:           newHandler(),
		ReadHeaderTimeout: 5 * time.Second,
	}

	log.Printf("api listening on %s", addr)
	if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		log.Fatal(err)
	}
}
