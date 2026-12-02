package main

import (
	"bytes"
	"strings"
	"testing"
)

func TestRun(t *testing.T) {
	tests := []struct {
		name       string
		args       []string
		wantCode   int
		wantOutput string // substring match
	}{
		{"no args prints usage", nil, 0, "Usage:"},
		{"version", []string{"version"}, 0, "spec_dia fuzzer 0.1.0"},
		{"run is unimplemented", []string{"run", "--target", "127.0.0.1:3868"}, 1, "not implemented until M2"},
		{"unknown command", []string{"bogus"}, 2, "Usage:"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var buf bytes.Buffer
			if code := run(tt.args, &buf); code != tt.wantCode {
				t.Errorf("exit code = %d, want %d", code, tt.wantCode)
			}
			if !strings.Contains(buf.String(), tt.wantOutput) {
				t.Errorf("output %q does not contain %q", buf.String(), tt.wantOutput)
			}
		})
	}
}
