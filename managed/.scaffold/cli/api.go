package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"time"
)

func apiTest(url string) error {
	if url == "" {
		return errors.New("set API_URL")
	}
	client := http.Client{Timeout: 2 * time.Second}
	var rows []map[string]any
	for attempt := 0; attempt < 30; attempt++ {
		if attempt > 0 {
			time.Sleep(time.Second)
		}
		resp, err := client.Get(url + "/approvals?select=title,state")
		if err == nil {
			data, e := io.ReadAll(resp.Body)
			resp.Body.Close()
			if resp.StatusCode == 200 && e == nil {
				if err := json.Unmarshal(data, &rows); err != nil {
					return err
				}
				break
			}
			err = fmt.Errorf("reading approvals: %s (%v)", resp.Status, e)
		}
		if attempt == 29 {
			return err
		}
	}
	if len(rows) != 1 || len(rows[0]) != 2 || rows[0]["title"] != "Review the project brief" || rows[0]["state"] != "pending" {
		return fmt.Errorf("unexpected API rows: %v", rows)
	}
	resp, err := client.Get(url + "/approval_receipt")
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 404 {
		return fmt.Errorf("expected 404 for private table, got %s", resp.Status)
	}
	return nil
}
