package main

import (
	"bytes"
	"strings"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
)

func TestLandingPageTemplates(t *testing.T) {
	pages, err := loadPageTemplates("../../templates")
	if err != nil {
		t.Fatal(err)
	}
	meta := models.PageData{Title: "Example", CanonicalURL: "https://clpr.tv/clips/game/example"}
	game := models.GameEntity{Name: "Chess", Slug: "chess-2"}
	clips := []models.Clip{{Title: "Endgame"}}
	for _, tc := range []struct {
		name    string
		data    any
		heading string
	}{
		{"streamer.html", models.StreamerPageData{PageData: meta, BroadcasterName: "Alice", TopClips: clips}, "Alice Clips"},
		{"game.html", models.GamePageData{PageData: meta, Game: game, TopClips: clips}, "Chess Clips"},
		{"streamer_game.html", models.StreamerGamePageData{PageData: meta, BroadcasterName: "Alice", Game: game, Clips: clips}, "Alice playing Chess"},
		{"best.html", models.BestOfPageData{PageData: meta, Period: "This Week", TopClips: clips}, "Best Twitch Clips: This Week"},
		{"404.html", models.PageData{Title: "Missing"}, "Page not found"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var out bytes.Buffer
			if err := pages.ExecuteTemplate(&out, tc.name, tc.data); err != nil {
				t.Fatal(err)
			}
			want := []string{"<!DOCTYPE html>", tc.heading + "</h1>", "</html>"}
			if tc.name != "404.html" {
				want = append(want, "Endgame", meta.CanonicalURL)
			}
			for _, part := range want {
				if !strings.Contains(out.String(), part) {
					t.Fatalf("missing %q in %d bytes", part, out.Len())
				}
			}
		})
	}
}
