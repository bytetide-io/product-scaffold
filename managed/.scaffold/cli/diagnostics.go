package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/exec"
	"regexp"
	"strconv"
	"strings"
)

var workflowName = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]{0,49}$`)

var itemID = regexp.MustCompile(`^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$`)

func diagnosticArgs(args []string) ([]string, error) {
	usage := errors.New("expected health | failures | inspect WORKFLOW | trace --item UUID (or --machine ID --shard ID in products on pg_statecharts) (optional --json)")
	if len(args) == 0 {
		return nil, usage
	}
	name, rest := args[0], args[1:]
	flags := flag.NewFlagSet(name, flag.ContinueOnError)
	flags.SetOutput(io.Discard)
	flags.Bool("json", false, "machine-readable output (default)")
	var params []string
	var item, machine, shard string
	switch name {
	case "health", "failures":
	case "inspect":
		if len(rest) == 0 || !workflowName.MatchString(rest[0]) {
			return nil, usage
		}
		params = append(params, "-v", "workflow="+rest[0])
		rest = rest[1:]
	case "trace":
		flags.StringVar(&item, "item", "", "item id")
		flags.StringVar(&machine, "machine", "", "machine id")
		flags.StringVar(&shard, "shard", "", "shard id")
	default:
		return nil, usage
	}
	if flags.Parse(rest) != nil || len(flags.Args()) != 0 {
		return nil, usage
	}
	if name == "trace" && item != "" {
		if !itemID.MatchString(item) || machine != "" || shard != "" {
			return nil, usage
		}
		params = append(params, "-v", "item="+item)
	} else if name == "trace" {
		m, machineErr := strconv.ParseUint(machine, 10, 63)
		s, shardErr := strconv.ParseUint(shard, 10, 63)
		if machineErr != nil || shardErr != nil || m == 0 {
			return nil, usage
		}
		params = append(params, "-v", fmt.Sprintf("machine=%d", m), "-v", fmt.Sprintf("shard=%d", s))
	}
	return params, nil
}

func diagnose(args []string) error {
	params, err := diagnosticArgs(args)
	if err != nil {
		return err
	}
	query, err := os.ReadFile("tools/diagnostics/" + args[0] + ".sql")
	if err != nil {
		return err
	}
	// Project SQL runs under the local observer, never the migration role.
	command := []string{"compose", "--env-file", ".scaffold/images.env", "exec", "-T", "db",
		"psql", "-XqAt", "-v", "ON_ERROR_STOP=1", "-U", "app_observer", "-d", "starter"}
	cmd := exec.Command("docker", append(command, params...)...)
	cmd.Stdin = io.MultiReader(strings.NewReader("BEGIN READ ONLY; SET LOCAL statement_timeout = '5s'; SET LOCAL TIME ZONE 'UTC';\n"),
		bytes.NewReader(query), strings.NewReader("\nROLLBACK;\n"))
	cmd.Stderr = os.Stderr
	out, err := cmd.Output()
	if err != nil {
		return fmt.Errorf("diagnostic failed: %w", err)
	}
	if !json.Valid(out) {
		return errors.New("expected one JSON document")
	}
	_, err = os.Stdout.Write(out)
	return err
}
