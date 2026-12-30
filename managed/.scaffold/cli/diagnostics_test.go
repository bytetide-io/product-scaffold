package main

import (
	"strings"
	"testing"
)

func TestDiagnosticArgs(t *testing.T) {
	params, err := diagnosticArgs(strings.Fields("trace --item 00000000-0000-0000-0000-0000000000a1"))
	if err != nil || strings.Join(params, " ") != "-v item=00000000-0000-0000-0000-0000000000a1" {
		t.Fatal("the item must reach the query")
	}
	for _, line := range []string{"health --json", "failures", "inspect approval --json", "trace --item 00000000-0000-0000-0000-0000000000a1 --json"} {
		if _, err := diagnosticArgs(strings.Fields(line)); err != nil {
			t.Errorf("%s: %v", line, err)
		}
	}
	for _, line := range []string{"", "../health", "health extra", "failures --item 1", "inspect --json", "inspect ../api", "trace", "trace --item 1", "trace --item 00000000-0000-0000-0000-0000000000a1 extra"} {
		if _, err := diagnosticArgs(strings.Fields(line)); err == nil {
			t.Errorf("accepted %q", line)
		}
	}
}
