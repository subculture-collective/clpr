//go:build integration

package handlers

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"

	"git.subcult.tv/subculture-collective/clpr/internal/models"
	"git.subcult.tv/subculture-collective/clpr/internal/repository"
	"git.subcult.tv/subculture-collective/clpr/internal/testutil"
	"github.com/gin-gonic/gin"
)

func TestGetGameByEitherID(t *testing.T) {
	gin.SetMode(gin.TestMode)
	pool := testutil.SetupTestDB(t)
	defer testutil.CleanupTestDB(t, pool)
	testutil.TruncateTables(t, pool, "games")
	games := repository.NewGameRepository(pool)
	game := &models.GameEntity{TwitchGameID: "509658", Name: "Just Chatting"}
	if err := games.Create(context.Background(), game); err != nil {
		t.Fatal(err)
	}
	router := gin.New()
	router.GET("/games/:gameId", NewGameHandler(games, nil, nil).GetGame)

	for id, want := range map[string]int{
		game.ID.String(): http.StatusOK,
		"509658":         http.StatusOK,
		"1":              http.StatusNotFound,
	} {
		recorder := httptest.NewRecorder()
		router.ServeHTTP(recorder, httptest.NewRequest(http.MethodGet, "/games/"+id, nil))
		if recorder.Code != want {
			t.Errorf("GET /games/%s: got %d, want %d", id, recorder.Code, want)
		}
	}
}
