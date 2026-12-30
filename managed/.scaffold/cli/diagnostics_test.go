package main

import (
	"strings"
	"testing"
)

func TestDiagnosticArgs(t *testing.T) {
	params, err := diagnosticArgs(strings.Fields("trace --machine 010 --shard 08"))
	if err != nil || strings.Join(params, " ") != "-v machine=10 -v shard=8" {
		t.Fatal("machine and shard IDs must parse as decimal")
	}
	for _, line := range []string{"health --json", "failures", "inspect approval --json", "trace --shard 0 --machine 9223372036854775807 --json", "trace --item 00000000-0000-0000-0000-0000000000a1 --json"} {
		if _, err := diagnosticArgs(strings.Fields(line)); err != nil {
			t.Errorf("%s: %v", line, err)
		}
	}
	for _, line := range []string{"", "../health", "health extra", "failures --machine 1", "inspect --json", "inspect ../api", "trace --machine 1", "trace --item 1", "trace --item 00000000-0000-0000-0000-0000000000a1 --shard 1", "trace --machine -1 --shard 1", "trace --machine 1 --shard 9223372036854775808"} {
		if _, err := diagnosticArgs(strings.Fields(line)); err == nil {
			t.Errorf("accepted %q", line)
		}
	}
}
