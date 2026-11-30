// Command fuzzer is the Diameter fuzzing engine of spec_dia.
//
// M0 only prints usage. The codec (M1), mutation engine (M2), and campaign
// worker (M3) will be added incrementally.
package main

import (
	"fmt"
	"os"
)

const usage = `spec_dia fuzzer

Usage:
  fuzzer version
  fuzzer run --target <host:port>   (not implemented until M2)
`

func main() {
	if len(os.Args) < 2 {
		fmt.Print(usage)
		return
	}

	switch os.Args[1] {
	case "version":
		fmt.Println("spec_dia fuzzer 0.1.0")
	case "run":
		fmt.Println("fuzzer run: not implemented until M2")
		os.Exit(1)
	default:
		fmt.Print(usage)
		os.Exit(2)
	}
}
