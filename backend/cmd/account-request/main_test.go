package main

import (
	"testing"

	"github.com/google/uuid"
)

func TestRequireExplicitIdentityAndAction(t *testing.T) {
	r := request{action: "plan", database: "fixture", user: uuid.NewString(), twitch: "123"}
	if !r.valid() {
		t.Fatal("valid plan refused")
	}
	r.action = "erase"
	if r.valid() {
		t.Fatal("allowed unconfirmed erasure")
	}
	r.confirm = true
	if !r.valid() {
		t.Fatal("confirmed erasure refused")
	}
	r.output = "export"
	if r.valid() {
		t.Fatal("combined export and erase")
	}
	r.action = "export"
	if r.valid() {
		t.Fatal("export accepted erase confirmation")
	}
	r.confirm = false
	if !r.valid() {
		t.Fatal("valid export refused")
	}
	r.twitch = ""
	if r.valid() {
		t.Fatal("missing Twitch identity accepted")
	}
}
