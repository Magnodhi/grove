package main

import (
	"strings"
	"testing"
)

func TestHookSession(t *testing.T) {
	for in, want := range map[string]string{
		`{"session_id":"aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee","hook_event_name":"Stop"}`: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
		``:            "",
		`not json`:    "",
		`{"other":1}`: "",
	} {
		if got := hookSession(strings.NewReader(in)); got != want {
			t.Errorf("hookSession(%q) = %q, want %q", in, got, want)
		}
	}
}
