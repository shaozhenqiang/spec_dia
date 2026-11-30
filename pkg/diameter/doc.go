// Package diameter implements a Diameter base protocol (RFC 6733) encoder
// and decoder designed for fuzzing.
//
// Unlike general-purpose Diameter libraries, this package deliberately keeps
// the raw byte representation under the caller's control, so it can construct
// intentionally invalid messages (bad lengths, unknown AVPs, illegal flags)
// while still parsing tolerant responses.
//
// The package is intentionally empty in M0. It will be implemented in M1
// following the learning plan in docs/03-learning-plan.md.
package diameter
