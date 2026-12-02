// Command fuzzer is the Diameter fuzzing engine of spec_dia.
//
// M0 only prints usage. The codec (M1), mutation engine (M2), and campaign
// worker (M3) will be added incrementally.
package main

import (
	"fmt"
	"io"
	"os"
)

const (
	usage = `spec_dia fuzzer

Usage:
  fuzzer version
  fuzzer run --target <host:port>   (not implemented until M2)
`
	version = "spec_dia fuzzer 0.1.0"
)

// run is the testable entry point: args excludes the program name, output goes
// to stdout, and the exit code is returned instead of calling os.Exit.
func run(args []string, stdout io.Writer) int {
	if len(args) == 0 {
		printf(stdout, "%s", usage)
		return 0
	}

	switch args[0] {
	case "version":
		printf(stdout, "%s\n", version)
		return 0
	case "run":
		printf(stdout, "fuzzer run: not implemented until M2\n")
		return 1
	default:
		printf(stdout, "%s", usage)
		return 2
	}
}

// printf writes to w. A failed write to a CLI's stdout is not actionable, so
// the error is deliberately dropped.
func printf(w io.Writer, format string, args ...any) {
	_, _ = fmt.Fprintf(w, format, args...)
}

func main() {
	os.Exit(run(os.Args[1:], os.Stdout))
}
